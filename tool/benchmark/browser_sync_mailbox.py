#!/usr/bin/env python3
"""Exercise the browser mailbox and companion on independent local HTTPS origins."""

import argparse
import asyncio
from functools import partial
import hashlib
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
import time

from playwright.sync_api import sync_playwright
import uvicorn

from browser_ai_media_gateway import chromium_launcher


ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "service" / "sync_mailbox"))
from easy_mailbox import Mailbox, MailboxStore, PROGRESS_BYTES  # noqa: E402

FIXTURE = """<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>Easy mailbox fixture</title>
<base href="/"></head><body><script src="/flutter_bootstrap.js" async></script></body></html>
"""
OUT_BUNDLE = "/v1/mailbox/outgoing/bundle"
OUT_PROGRESS = "/v1/mailbox/outgoing/progress"
PREFIXES = ("/hidden-etag", "/oversize", "/redirect")


class QuietPage(SimpleHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        if self.path != "/mailbox-fixture.html":
            return super().do_GET()
        body = FIXTURE.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def page_server(directory, certificate, key):
    server = ThreadingHTTPServer(("127.0.0.1", 0), partial(QuietPage, directory=directory))
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.load_cert_chain(certificate, key)
    server.socket = tls.wrap_socket(server.socket, server_side=True)
    return server


class FaultRelay:
    def __init__(self, store, approved, sender, recipient):
        self.app = Mailbox(store, [approved])
        self.approved = approved.encode()
        self.sender = f"Bearer {sender}".encode()
        self.recipient = f"Bearer {recipient}".encode()
        self.requests = []
        self.preflights = set()
        self.faults = []
        self.failures = []
        self.committed_bundle_dropped = False
        self.refused_receipt = False
        self.interrupted_receipt = None
        self.committed_receipt_dropped = False

    async def __call__(self, scope, receive, send):
        path = scope["path"]
        method = scope["method"]
        request_headers = dict(scope["headers"])
        origin = request_headers.get(b"origin")
        token = request_headers.get(b"authorization")
        if b"cookie" in request_headers or b"referer" in request_headers:
            self.failures.append("The browser sent an ambient cookie or referrer.")
        self.requests.append((method, path, origin, token is not None))
        if method == "OPTIONS" and origin == self.approved:
            self.preflights.update(
                name.strip() for name in
                request_headers.get(b"access-control-request-headers", b"").split(b",")
            )
        for prefix in PREFIXES:
            if path.startswith(f"{prefix}/"):
                return await self._probe(prefix, scope, receive, send)
        if path == "/unexpected-target":
            self.failures.append("The browser followed a mailbox redirect.")
        if origin == self.approved and method == "PUT":
            if path == OUT_BUNDLE and token == self.sender and not self.committed_bundle_dropped:
                self.committed_bundle_dropped = True
                return await self._commit_then_drop(
                    scope, receive, send, "bundle-response-lost-after-commit"
                )
            if path == OUT_PROGRESS and token == self.recipient:
                if not self.refused_receipt:
                    self.refused_receipt = True
                    self.faults.append("receipt-refused-403")
                    await self._send(send, 403)
                    return
                payload = bytearray()
                while True:
                    event = await receive()
                    payload.extend(event.get("body", b""))
                    if not event.get("more_body"):
                        break
                digest = hashlib.sha256(payload).digest()
                if self.interrupted_receipt is None:
                    self.interrupted_receipt = digest
                    self.faults.append("receipt-interrupted-before-commit")
                if self.interrupted_receipt == digest:
                    # Chromium can retry an idempotent PUT after a reset. Drop
                    # every attempt for this one sealed receipt.
                    await self._drop(send)
                    return

                async def received():
                    return {"type": "http.request", "body": bytes(payload)}

                if not self.committed_receipt_dropped:
                    self.committed_receipt_dropped = True
                    return await self._commit_then_drop(
                        scope, received, send, "receipt-response-lost-after-commit"
                    )
                return await self.app(scope, received, send)
        await self.app(scope, receive, send)

    async def _commit_then_drop(self, scope, receive, send, fault):
        response_status = []

        async def withhold(message):
            if message["type"] == "http.response.start":
                response_status.append(message["status"])

        await self.app(scope, receive, withhold)
        if response_status != [204]:
            self.failures.append(f"{fault} never became durable.")
        self.faults.append(fault)
        await self._drop(send)

    async def _drop(self, send):
        # The fixture uses Uvicorn's pinned h11 protocol. Dropping its socket
        # tests a real network error without replacing the companion's storage.
        cycle = send.__self__
        cycle.disconnected = True
        cycle.transport.abort()
        await asyncio.sleep(0)

    async def _send(self, send, status, headers=(), data=b""):
        await send({"type": "http.response.start", "status": status, "headers": [
            (b"access-control-allow-origin", self.approved),
            (b"access-control-expose-headers", b"ETag"),
            (b"cache-control", b"no-store"),
            *headers,
        ]})
        await send({"type": "http.response.body", "body": data})

    async def _probe(self, prefix, scope, receive, send):
        route = {**scope, "path": scope["path"][len(prefix):]}
        # The genuine companion authorizes and answers the CORS preflight.
        if scope["method"] == "OPTIONS":
            return await self.app(route, receive, send)
        if prefix == "/hidden-etag":
            async def hide(message):
                if message["type"] == "http.response.start":
                    message = {**message, "headers": [
                        (name, value) for name, value in message["headers"]
                        if name != b"access-control-expose-headers"
                    ]}
                await send(message)
            return await self.app(route, receive, hide)
        if prefix == "/redirect":
            return await self._send(
                send, 307, [(b"location", b"/unexpected-target")],
            )
        packet = b"a" * (PROGRESS_BYTES + 1)
        tag = f'"{hashlib.sha256(packet).hexdigest()}"'.encode()
        # With no Content-Length declaration, the browser applies its stream cap.
        return await self._send(send, 200, [(b"etag", tag)], packet)


def verify_browser(browser, app, relay, sender, recipient, denied=False):
    options = {
        "endpoint": relay,
        "senderToken": sender,
        "recipientToken": recipient,
        "deniedOrigin": denied,
        "workflow": "mailbox",
    }
    browser_context = browser.new_context(service_workers="block")
    browser_context.add_cookies([{
        "name": "synthetic-ambient-cookie", "value": "fixture",
        "domain": "127.0.0.1", "path": "/", "secure": True,
    }])
    browser_context.add_init_script(
        f"""window.easyMailboxFixture = {json.dumps(options)};
        window.easyMailboxFetchPolicy = [];
        const realFetch = window.fetch;
        window.fetch = function(url, init) {{
          if (String(url).startsWith(window.easyMailboxFixture.endpoint + '/')) {{
            window.easyMailboxFetchPolicy.push([init.credentials, init.cache,
              init.redirect, init.referrerPolicy, init.keepalive]);
          }}
          return realFetch.call(this, url, init);
        }};"""
    )
    external = []

    def observe_request(request):
        if not request.url.startswith((app + "/", relay + "/", "blob:", "data:")):
            external.append(request.url)

    browser_context.on("request", observe_request)
    page = browser_context.new_page()
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    try:
        page.goto(f"{app}/mailbox-fixture.html", wait_until="domcontentloaded", timeout=45000)
        page.wait_for_function("window.easyMailboxFixtureResult", timeout=90000)
        result = page.evaluate("window.easyMailboxFixtureResult")
        if result.get("failure"):
            raise AssertionError(result)
        calls = page.evaluate("window.easyMailboxFetchPolicy")
        assert calls and all(call == ["omit", "no-store", "error", "no-referrer", False]
                             for call in calls)
        assert not errors and not external, (errors, external)
        return result
    finally:
        browser_context.close()


def verify_replacement(browser, app):
    """Run two independent Flutter runtimes on one browser installation."""
    context = browser.new_context(service_workers="block")

    def open_tab(workflow, previous=None):
        page = context.new_page()
        options = {"workflow": workflow, **(previous or {})}
        page.add_init_script(
            f"""window.easyMailboxFixture = {json.dumps(options)};
            window.easyReplacementGate = new Promise(resolve => {{
              window.easyReleaseReplacement = resolve;
            }});"""
        )
        page.goto(f"{app}/mailbox-fixture.html", wait_until="domcontentloaded", timeout=45000)
        return page

    def result(page):
        page.wait_for_function("window.easyMailboxFixtureResult", timeout=90000)
        outcome = page.evaluate("window.easyMailboxFixtureResult")
        assert not outcome.get("failure"), outcome
        return outcome

    try:
        first = open_tab("seed")
        previous = result(first)
        first.close()
        left = open_tab("replace", previous)
        right = open_tab("replace", previous)
        for page in [left, right]:
            page.wait_for_function(
                "window.easyReplacementReady || window.easyMailboxFixtureResult",
                timeout=90000,
            )
            assert page.evaluate("window.easyReplacementReady") is True, result(page)
        for page in [left, right]:
            page.evaluate("window.easyReleaseReplacement()")
        outcomes = [result(page) for page in [left, right]]
        assert sum(outcome["active"] for outcome in outcomes) == 1, outcomes
        assert any(outcome.get("staleSigningDenied") for outcome in outcomes), outcomes
        winner = next(outcome for outcome in outcomes if outcome["active"])
        left.close()
        right.close()
        restarted = result(open_tab("restart", previous))
        assert restarted.pop("fingerprint") == winner["fingerprint"], restarted
        return {"concurrentTabsChoseOneFreshIdentity": True, **restarted}
    finally:
        context.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--flutter", default="flutter")
    parser.add_argument("--chromium", default="chromium")
    parser.add_argument("--built-web", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="easy-mailbox-chromium-") as temporary:
        directory = Path(temporary)
        web_build = args.built_web or directory / "web"
        if args.built_web is None:
            subprocess.run([
                args.flutter, "build", "web", "--no-pub", "--no-web-resources-cdn",
                "--no-wasm-dry-run", "--target", "tool/benchmark/browser_sync_mailbox_fixture.dart",
                "--output", web_build,
            ], cwd=ROOT, check=True, timeout=360)
        wrapper, cert, key = chromium_launcher(directory, args.chromium)
        with page_server(web_build, cert, key) as approved, page_server(web_build, cert, key) as denied:
            app = f"https://127.0.0.1:{approved.server_port}"
            other = f"https://127.0.0.1:{denied.server_port}"
            store = MailboxStore.initialize(directory / "relay.sqlite3")
            _, sender, recipient = store.create_pair()
            relay = FaultRelay(store, app, sender, recipient)
            with socket.socket() as listener:
                listener.bind(("127.0.0.1", 0))
                listener.listen(128)
                address = f"https://127.0.0.1:{listener.getsockname()[1]}"
                server = uvicorn.Server(uvicorn.Config(
                    relay, http="h11", loop="asyncio", lifespan="off",
                    ssl_certfile=cert, ssl_keyfile=key, access_log=False,
                    log_level="error", proxy_headers=False,
                ))
                workers = [
                    threading.Thread(target=approved.serve_forever, daemon=True),
                    threading.Thread(target=denied.serve_forever, daemon=True),
                    threading.Thread(target=server.run, kwargs={"sockets": [listener]}, daemon=True),
                ]
                for worker in workers:
                    worker.start()
                try:
                    deadline = time.monotonic() + 10
                    while not server.started and time.monotonic() < deadline:
                        time.sleep(0.01)
                    assert server.started, "TLS companion did not start."
                    with sync_playwright() as control:
                        browser = control.chromium.launch(executable_path=str(wrapper), args=[
                            "--enable-unsafe-swiftshader", "--use-gl=angle", "--use-angle=swiftshader",
                            "--no-proxy-server",
                            "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1",
                        ])
                        try:
                            result = verify_browser(browser, app, address, sender, recipient)
                            result.update(verify_browser(browser, other, address, sender, recipient, True))
                            result.update(verify_replacement(browser, app))
                        finally:
                            browser.close()
                    denied_requests = [method for method, _, origin, _ in relay.requests
                                       if origin == other.encode()]
                    assert denied_requests == ["OPTIONS"], denied_requests
                    assert {b"authorization", b"if-match", b"if-none-match"} <= relay.preflights
                    assert relay.faults == [
                        "bundle-response-lost-after-commit", "receipt-refused-403",
                        "receipt-interrupted-before-commit", "receipt-response-lost-after-commit",
                    ], relay.faults
                    assert not relay.failures, relay.failures
                    print(json.dumps(result, sort_keys=True))
                finally:
                    server.should_exit = True
                    approved.shutdown()
                    denied.shutdown()
                    for worker in workers:
                        worker.join(timeout=10)


if __name__ == "__main__":
    main()
