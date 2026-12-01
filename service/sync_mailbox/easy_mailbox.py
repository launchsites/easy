"""Private HTTPS mailbox storage for Easy's encrypted sync frames."""

import argparse
import asyncio
import base64
from contextlib import closing, contextmanager
import hashlib
from ipaddress import IPv6Address
import os
from pathlib import Path
import re
import secrets
import sqlite3
import time
from urllib.parse import urlsplit


BUNDLE_BYTES = 1024 * 1024 + 117
PROGRESS_BYTES = 8192
LIMITS = {"bundle": BUNDLE_BYTES, "progress": PROGRESS_BYTES}
APPLICATION_ID = 0x454D4258
SCHEMA_VERSION = 1
MAX_MAILBOXES = 128
REQUESTS_PER_MINUTE = 120
TOKEN = re.compile(rb"Bearer ([A-Za-z0-9_-]{43})")
TAG = re.compile(rb'"[a-f0-9]{64}"')
SLOT = re.compile(r"/v1/mailbox/(incoming|outgoing)/(bundle|progress)")
ORIGIN_HOST_PART = re.compile(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?")
ORIGIN_HEADERS = {b"origin", b"access-control-request-method", b"access-control-request-headers"}
TRANSFER_HEADERS = {
    b"authorization", b"content-length", b"content-type", b"content-encoding",
    b"if-match", b"if-none-match", b"transfer-encoding",
}
CORS_HEADER_NAMES = b"Authorization, Content-Type, If-Match, If-None-Match"
CORS_ALLOWED_HEADERS = {name.strip().lower() for name in CORS_HEADER_NAMES.split(b",")}
SCHEMA = f"""
CREATE TABLE mailbox (
    id TEXT PRIMARY KEY CHECK(length(id) = 32)
) STRICT;
CREATE TABLE grant_token (
    mailbox TEXT NOT NULL REFERENCES mailbox(id),
    side INTEGER NOT NULL CHECK(side IN (0, 1)),
    digest BLOB NOT NULL UNIQUE CHECK(length(digest) = 32),
    PRIMARY KEY (mailbox, side)
) STRICT;
CREATE TABLE slot (
    mailbox TEXT NOT NULL REFERENCES mailbox(id),
    sender INTEGER NOT NULL CHECK(sender IN (0, 1)),
    kind TEXT NOT NULL CHECK(kind IN ('bundle', 'progress')),
    etag TEXT NOT NULL CHECK(length(etag) = 66),
    payload BLOB NOT NULL CHECK(
      length(payload) BETWEEN 1 AND
      CASE kind WHEN 'bundle' THEN {BUNDLE_BYTES} ELSE {PROGRESS_BYTES} END
    ),
    PRIMARY KEY (mailbox, sender, kind)
) STRICT;
"""


class ResponseError(Exception):
    def __init__(self, status):
        super().__init__(status)
        self.status = status


def _hash(value):
    return hashlib.sha256(value).digest()


def _token():
    material = secrets.token_bytes(32)
    return base64.urlsafe_b64encode(material).rstrip(b"=").decode(), _hash(material)


def _authorization(header):
    match = TOKEN.fullmatch(header or b"")
    if match is None:
        raise ResponseError(401)
    token = match.group(1) + b"="
    material = base64.urlsafe_b64decode(token)
    if base64.urlsafe_b64encode(material) != token:
        raise ResponseError(401)
    return _hash(material)


def _browser_origin(origin):
    failure = ValueError("Enter an exact HTTPS origin such as https://easy.example.org.")
    if not origin.isascii() or len(origin) > 300:
        raise failure
    try:
        parts = urlsplit(origin)
        host = parts.hostname or ""
        port = parts.port
        if ":" in host and "%" not in host:
            host = f"[{IPv6Address(host).compressed}]"
        elif not all(ORIGIN_HOST_PART.fullmatch(part) for part in host.rstrip(".").split(".")):
            raise failure
    except ValueError:
        raise failure from None
    suffix = f":{port}" if port not in (None, 443) else ""
    if origin != f"https://{host}{suffix}" or port == 0:
        raise failure
    return origin.encode("ascii")


class MailboxStore:
    def __init__(self, path):
        self.path = path.absolute()
        with self._connection():
            pass

    @staticmethod
    def initialize(path):
        path = path.absolute()
        path.parent.mkdir(parents=True, mode=0o700, exist_ok=True)
        try:
            descriptor = os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
        except FileExistsError:
            pass
        else:
            os.close(descriptor)
        with closing(sqlite3.connect(path, timeout=5)) as db:
            db.execute("PRAGMA synchronous=FULL")
            db.execute("BEGIN IMMEDIATE")
            application = db.execute("PRAGMA application_id").fetchone()[0]
            version = db.execute("PRAGMA user_version").fetchone()[0]
            if (application, version) == (APPLICATION_ID, SCHEMA_VERSION):
                db.commit()
                db.execute("PRAGMA journal_mode=WAL")
                return MailboxStore(path)
            has_records = db.execute(
                "SELECT 1 FROM sqlite_schema WHERE name NOT LIKE 'sqlite_%' LIMIT 1"
            ).fetchone()
            if application != 0 or version != 0 or has_records:
                raise sqlite3.DatabaseError("Unsupported mailbox database.")
            for statement in SCHEMA.strip().rstrip(";").split(";"):
                db.execute(statement)
            db.execute(f"PRAGMA application_id={APPLICATION_ID}")
            db.execute(f"PRAGMA user_version={SCHEMA_VERSION}")
            db.commit()
            db.execute("PRAGMA journal_mode=WAL")
        return MailboxStore(path)

    @contextmanager
    def _connection(self):
        uri = self.path.as_uri() + "?mode=rw"
        with closing(sqlite3.connect(uri, uri=True, timeout=5, isolation_level=None)) as db:
            db.execute("PRAGMA foreign_keys=ON")
            db.execute("PRAGMA synchronous=FULL")
            if (
                db.execute("PRAGMA application_id").fetchone()[0] != APPLICATION_ID
                or db.execute("PRAGMA user_version").fetchone()[0] != SCHEMA_VERSION
            ):
                raise sqlite3.DatabaseError("Unsupported mailbox database.")
            yield db

    @contextmanager
    def _transaction(self, write=False):
        with self._connection() as db:
            db.execute("BEGIN IMMEDIATE" if write else "BEGIN")
            try:
                yield db
                db.commit()
            except BaseException:
                db.rollback()
                raise

    def create_pair(self):
        key = secrets.token_hex(16)
        left, left_hash = _token()
        right, right_hash = _token()
        with self._transaction(write=True) as db:
            if db.execute("SELECT count(*) FROM mailbox").fetchone()[0] >= MAX_MAILBOXES:
                raise ValueError("This relay has reached its mailbox limit.")
            db.execute("INSERT INTO mailbox VALUES (?)", (key,))
            db.executemany(
                "INSERT INTO grant_token VALUES (?, ?, ?)",
                [(key, 0, left_hash), (key, 1, right_hash)],
            )
        return key, left, right

    def rotate(self, mailbox, side):
        token, digest = _token()
        with self._transaction(write=True) as db:
            if not db.execute("SELECT 1 FROM mailbox WHERE id=?", (mailbox,)).fetchone():
                raise ValueError("Mailbox not found.")
            db.execute(
                """INSERT INTO grant_token VALUES (?, ?, ?)
                   ON CONFLICT(mailbox, side) DO UPDATE SET digest=excluded.digest""",
                (mailbox, side, digest),
            )
        return token

    def revoke(self, mailbox, side):
        with self._transaction(write=True) as db:
            return db.execute(
                "DELETE FROM grant_token WHERE mailbox=? AND side=?", (mailbox, side)
            ).rowcount == 1

    @staticmethod
    def _approved(db, digest):
        row = db.execute(
            "SELECT mailbox, side FROM grant_token WHERE digest=?", (digest,)
        ).fetchone()
        if row is None:
            raise ResponseError(401)
        return row

    def check(self, digest):
        with self._connection() as db:
            self._approved(db, digest)

    def ready(self):
        with self._connection():
            pass

    def read(self, digest, incoming, kind):
        with self._transaction() as db:
            mailbox, side = self._approved(db, digest)
            return db.execute(
                "SELECT etag, payload FROM slot WHERE mailbox=? AND sender=? AND kind=?",
                (mailbox, 1 - side if incoming else side, kind),
            ).fetchone()

    def publish(self, digest, kind, previous, payload):
        etag = f'"{hashlib.sha256(payload).hexdigest()}"'
        with self._transaction(write=True) as db:
            mailbox, side = self._approved(db, digest)
            current = db.execute(
                "SELECT etag FROM slot WHERE mailbox=? AND sender=? AND kind=?",
                (mailbox, side, kind),
            ).fetchone()
            if previous != (None if current is None else current[0]):
                raise ResponseError(412)
            db.execute(
                """INSERT INTO slot VALUES (?, ?, ?, ?, ?)
                   ON CONFLICT(mailbox, sender, kind)
                   DO UPDATE SET etag=excluded.etag, payload=excluded.payload""",
                (mailbox, side, kind, etag, payload),
            )
        return etag


class Mailbox:
    def __init__(self, store, allowed_origins=()):
        self.store = store
        self._allowed_origins = frozenset(_browser_origin(value) for value in allowed_origins)
        self._remaining = {}
        self._minute = -1

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            raise RuntimeError("The mailbox only serves HTTP.")
        origin = None
        is_preflight = scope["method"] == "OPTIONS"
        try:
            origin_headers = _header_values(scope["headers"], ORIGIN_HEADERS)
            candidate = origin_headers.get(b"origin")
            if candidate is not None and candidate not in self._allowed_origins:
                raise ResponseError(403)
            origin = candidate
            if is_preflight and origin is not None:
                status, headers, data = self._preflight(scope, origin_headers)
            else:
                status, headers, data = await self._request(scope, receive)
        except ResponseError as error:
            status, headers, data = error.status, (), b""
            if status == 401:
                headers = ((b"www-authenticate", b"Bearer"),)
        except sqlite3.Error:
            status, headers, data = 503, (), b""
        if status is None:
            return
        common = [
            (b"cache-control", b"no-store"),
            (b"x-content-type-options", b"nosniff"),
            (b"vary", b"Origin, Access-Control-Request-Method, Access-Control-Request-Headers"
             if is_preflight else b"Origin"),
        ]
        if origin is not None:
            common.extend([
                (b"access-control-allow-origin", origin),
                (b"access-control-expose-headers", b"ETag, Content-Encoding"),
            ])
        if status != 204:
            common.append((b"content-length", str(len(data)).encode()))
        await send({"type": "http.response.start", "status": status,
                    "headers": common + list(headers)})
        await send({"type": "http.response.body", "body": data})

    def _preflight(self, scope, headers):
        method = headers.get(b"access-control-request-method")
        raw = headers.get(b"access-control-request-headers")
        requested = set() if raw is None else {part.strip().lower() for part in raw.split(b",")}
        if (scope.get("query_string") or SLOT.fullmatch(scope["path"]) is None
                or method not in (b"GET", b"PUT") or not requested <= CORS_ALLOWED_HEADERS):
            raise ResponseError(403)
        return 204, (
            (b"access-control-allow-methods", b"GET, PUT"),
            (b"access-control-allow-headers", CORS_HEADER_NAMES),
        ), b""

    async def _request(self, scope, receive):
        method = scope["method"]
        if scope.get("query_string"):
            raise ResponseError(400)
        if scope["path"] == "/health" and method == "GET":
            await asyncio.to_thread(self.store.ready)
            return 200, ((b"content-type", b"text/plain"),), b"ready"
        match = SLOT.fullmatch(scope["path"])
        if match is None:
            raise ResponseError(404)
        incoming = match.group(1) == "incoming"
        kind = match.group(2)
        if method not in ("GET", "PUT"):
            raise ResponseError(405)
        headers = _header_values(scope["headers"], TRANSFER_HEADERS)
        digest = _authorization(headers.get(b"authorization"))
        await asyncio.to_thread(self.store.check, digest)
        self._consume_budget(digest)
        if method == "GET":
            found = await asyncio.to_thread(self.store.read, digest, incoming, kind)
            if found is None:
                raise ResponseError(404)
            etag, payload = found
            return 200, ((b"etag", etag.encode()),
                         (b"content-type", b"application/octet-stream")), payload
        if incoming:
            raise ResponseError(403)
        previous = _precondition(headers)
        length = _body_length(headers, LIMITS[kind])
        try:
            payload = await asyncio.wait_for(_read_body(receive, length), 10)
        except TimeoutError:
            raise ResponseError(408) from None
        if payload is None:
            return None, (), b""
        etag = await asyncio.to_thread(self.store.publish, digest, kind, previous, payload)
        return 204, ((b"etag", etag.encode()),), b""

    def _consume_budget(self, digest):
        minute = int(time.monotonic() // 60)
        if minute != self._minute:
            self._remaining.clear()
            self._minute = minute
        remaining = self._remaining.get(digest, REQUESTS_PER_MINUTE)
        if remaining == 0:
            raise ResponseError(429)
        self._remaining[digest] = remaining - 1


def _header_values(headers, understood):
    values = {}
    for name, value in headers:
        if name not in understood:
            continue
        if name in values:
            raise ResponseError(400)
        values[name] = value
    return values


def _precondition(headers):
    active = headers.get(b"if-match")
    absent = headers.get(b"if-none-match")
    if active is None and absent == b"*":
        return None
    if absent is None and TAG.fullmatch(active or b""):
        return active.decode()
    raise ResponseError(428)


def _body_length(headers, maximum):
    if (
        headers.get(b"content-type") != b"application/octet-stream"
        or headers.get(b"content-encoding", b"identity") != b"identity"
    ):
        raise ResponseError(415)
    stated = headers.get(b"content-length", b"")
    if b"transfer-encoding" in headers or not re.fullmatch(rb"[0-9]{1,7}", stated):
        raise ResponseError(411)
    length = int(stated)
    if length < 1 or length > maximum:
        raise ResponseError(413)
    return length


async def _read_body(receive, length):
    payload = bytearray()
    while True:
        event = await receive()
        if event["type"] == "http.disconnect":
            return None
        piece = event.get("body", b"")
        if len(piece) > length - len(payload):
            raise ResponseError(413)
        payload.extend(piece)
        if not event.get("more_body", False):
            if len(payload) != length:
                raise ResponseError(400)
            return bytes(payload)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--database", type=Path, required=True)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("init")
    commands.add_parser("pair")
    for name in ("rotate", "revoke"):
        command = commands.add_parser(name)
        command.add_argument("mailbox")
        command.add_argument("side", choices=("a", "b"))
    serve = commands.add_parser("serve")
    serve.add_argument("--host", default="127.0.0.1")
    serve.add_argument("--port", type=int, default=8783)
    serve.add_argument("--tls-cert")
    serve.add_argument("--tls-key")
    serve.add_argument(
        "--allow-origin", action="append", default=[],
        help="Allow one exact HTTPS browser origin. Repeat to allow another origin.",
    )
    args = parser.parse_args()
    os.umask(0o077)
    try:
        if args.command == "init":
            MailboxStore.initialize(args.database)
            return
        store = MailboxStore(args.database)
        if args.command == "pair":
            mailbox, left, right = store.create_pair()
            print(f"Mailbox: {mailbox}\nDevice A: {left}\nDevice B: {right}")
        elif args.command == "rotate":
            print(store.rotate(args.mailbox, int(args.side == "b")))
        elif args.command == "revoke":
            if not store.revoke(args.mailbox, int(args.side == "b")):
                parser.error("This mailbox side has no active token.")
        elif args.command == "serve":
            if bool(args.tls_cert) != bool(args.tls_key):
                parser.error("Supply both TLS files or terminate TLS at your reverse proxy.")
            import uvicorn
            uvicorn.run(
                Mailbox(store, args.allow_origin), host=args.host, port=args.port, lifespan="off",
                ssl_certfile=args.tls_cert, ssl_keyfile=args.tls_key,
                ws="none", proxy_headers=False, access_log=False, server_header=False,
                workers=1, limit_concurrency=32, timeout_keep_alive=5,
                timeout_graceful_shutdown=10,
            )
    except (sqlite3.Error, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
