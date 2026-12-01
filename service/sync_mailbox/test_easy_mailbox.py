import asyncio
import base64
from contextlib import closing
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest import mock

from easy_mailbox import Mailbox, MailboxStore, PROGRESS_BYTES


OUTBOX = "/v1/mailbox/outgoing/bundle"
INBOX = "/v1/mailbox/incoming/bundle"
OUT_RECEIPT = "/v1/mailbox/outgoing/progress"
IN_RECEIPT = "/v1/mailbox/incoming/progress"


class MailboxTest(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.path = Path(self.temporary.name) / "relay.sqlite3"
        self.store = MailboxStore.initialize(self.path)
        self.app = Mailbox(self.store)
        self.pair, self.left, self.right = self.store.create_pair()

    async def request(self, path, token=None, *, method="GET", headers=(), body=b"", receive=None):
        request_headers = list(headers)
        if token is not None:
            request_headers.append((b"authorization", f"Bearer {token}".encode()))
        sent = []

        async def default_body():
            return {"type": "http.request", "body": body}

        async def send(message):
            sent.append(message)

        await self.app({
            "type": "http", "path": path, "method": method,
            "query_string": b"", "headers": request_headers,
        }, receive or default_body, send)
        if not sent:
            return None
        return sent[0]["status"], dict(sent[0]["headers"]), sent[1]["body"]

    async def publish(self, token, payload, *, path=OUTBOX, etag=None, receive=None):
        precondition = (b"if-none-match", b"*") if etag is None else (b"if-match", etag)
        headers = [
            precondition,
            (b"content-type", b"application/octet-stream"),
            (b"content-length", str(len(payload)).encode()),
        ]
        return await self.request(
            path, token, method="PUT", headers=headers, body=payload, receive=receive,
        )

    async def test_pair_scope_and_restart(self):
        _, other, _ = self.store.create_pair()
        published = await self.publish(self.left, b"sealed fixture")
        self.assertEqual(published[0], 204)
        self.assertEqual((await self.request(INBOX, self.right))[2], b"sealed fixture")
        self.assertEqual((await self.request(INBOX, other))[0], 404)
        self.assertEqual((await self.request(INBOX))[0], 401)
        self.assertEqual((await self.publish(self.right, b"wrong direction", path=INBOX))[0], 403)
        self.assertEqual((await self.publish(self.right, b"receipt", path=OUT_RECEIPT))[0], 204)
        self.assertEqual((await self.request(IN_RECEIPT, self.left))[2], b"receipt")

        self.app = Mailbox(MailboxStore(self.path))
        reopened = await self.request(INBOX, self.right)
        self.assertEqual(reopened[1][b"etag"], published[1][b"etag"])
        self.assertEqual(reopened[2], b"sealed fixture")
        with closing(sqlite3.connect(self.path)) as db:
            digest = db.execute(
                "SELECT digest FROM grant_token WHERE mailbox=? AND side=0", (self.pair,)
            ).fetchone()[0]
        self.assertNotEqual(digest, base64.urlsafe_b64decode(self.left + "="))
        self.assertEqual(len(digest), 32)

    async def test_stale_writers_and_interrupted_uploads(self):
        first = await self.publish(self.left, b"initial")
        etag = first[1][b"etag"]
        samples = iter([
            {"type": "http.request", "body": b"par", "more_body": True},
            {"type": "http.disconnect"},
        ])

        async def interrupt():
            return next(samples)

        self.assertIsNone(
            await self.publish(self.left, b"pending", etag=etag, receive=interrupt)
        )
        self.assertEqual((await self.request(INBOX, self.right))[2], b"initial")
        results = await asyncio.gather(
            self.publish(self.left, b"competing edit A", etag=etag),
            self.publish(self.left, b"competing edit B", etag=etag),
        )
        self.assertEqual(sorted(result[0] for result in results), [204, 412])
        winner = results[0][0] == 204
        accepted = b"competing edit A" if winner else b"competing edit B"
        self.assertEqual((await self.request(INBOX, self.right))[2], accepted)

    async def test_revocation_stops_a_write_that_already_started(self):
        first = await self.publish(self.left, b"durable")
        etag = first[1][b"etag"]

        async def rotate_during_upload():
            self.store.revoke(self.pair, 0)
            return {"type": "http.request", "body": b"follow-on"}

        self.assertEqual(
            (await self.publish(
                self.left, b"follow-on", etag=etag, receive=rotate_during_upload,
            ))[0],
            401,
        )
        self.assertEqual((await self.request(INBOX, self.right))[2], b"durable")
        replacement = self.store.rotate(self.pair, 0)
        self.assertEqual((await self.request(OUTBOX, self.left))[0], 401)
        self.assertEqual((await self.request(OUTBOX, replacement))[2], b"durable")

    async def test_limits_reject_before_reading_the_request(self):
        async def unread():
            self.fail("an invalid request must be rejected before reading its body")

        self.assertEqual(
            (await self.publish(
                self.left, b"x" * (PROGRESS_BYTES + 1),
                path=OUT_RECEIPT, receive=unread,
            ))[0],
            413,
        )
        self.assertEqual(
            (await self.request(OUTBOX, self.left, method="PUT", receive=unread))[0],
            428,
        )
        self.assertEqual(
            (await self.publish("bad token", b"small", receive=unread))[0],
            401,
        )
        with mock.patch("easy_mailbox.REQUESTS_PER_MINUTE", 1):
            self.app = Mailbox(self.store)
            self.assertEqual((await self.request(OUTBOX, self.left))[0], 404)
            self.assertEqual((await self.request(OUTBOX, self.left))[0], 429)

    def test_initialize_can_resume_an_empty_file(self):
        interrupted = self.path.with_name("interrupted.sqlite3")
        interrupted.touch()
        self.assertEqual(len(MailboxStore.initialize(interrupted).create_pair()), 3)
        unrelated = self.path.with_name("unrelated.sqlite3")
        with closing(sqlite3.connect(unrelated)) as db:
            db.execute("CREATE TABLE user_records (title TEXT)")
        with self.assertRaises(sqlite3.DatabaseError):
            MailboxStore.initialize(unrelated)


if __name__ == "__main__":
    unittest.main()
