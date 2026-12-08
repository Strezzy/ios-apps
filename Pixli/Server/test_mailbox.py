import hashlib
import http.client
import json
import secrets
import sqlite3
import tempfile
import threading
import time
import unittest
import uuid
from pathlib import Path

from mailbox import Config, Mailboxes, MailboxError, Server, MAX_TTL, RateLimiter


class MailboxTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.key = secrets.token_urlsafe(32)
        self.config = Config(str(Path(self.temp.name) / "relay.sqlite"), self.key,
                             max_blob=1024, max_mailbox_bytes=2048, max_total_bytes=4096,
                             max_mailboxes=5, max_messages=4)
        self.store = Mailboxes(self.config)
        self.box = self.store.create(self.key)
        self.identifier = str(uuid.uuid4())
        self.payload = b"\x01end-to-end-ciphertext-not-a-photo"

    def tearDown(self):
        self.temp.cleanup()

    def put(self, payload=None, identifier=None, ttl=60):
        return self.store.put(self.box["id"], identifier or self.identifier, self.box["dropToken"],
                              payload or self.payload, ttl)

    def test_only_read_capability_can_fetch_or_acknowledge(self):
        self.put()
        with self.assertRaises(MailboxError) as problem:
            self.store.get(self.box["id"], self.identifier, self.box["dropToken"])
        self.assertEqual(problem.exception.status, 401)
        with self.assertRaises(MailboxError):
            self.store.acknowledge(self.box["id"], self.identifier, self.box["dropToken"])
        self.assertEqual(self.store.get(self.box["id"], self.identifier, self.box["readToken"]), self.payload)

    def test_read_capability_cannot_enqueue(self):
        with self.assertRaises(MailboxError):
            self.store.put(self.box["id"], self.identifier, self.box["readToken"], self.payload, 60)

    def test_retry_is_idempotent_and_different_ciphertext_conflicts(self):
        self.assertTrue(self.put())
        self.assertFalse(self.put())
        self.assertEqual(len(self.store.list(self.box["id"], self.box["readToken"])), 1)
        with self.assertRaises(MailboxError) as problem:
            self.put(b"different ciphertext")
        self.assertEqual(problem.exception.status, 409)

    def test_ack_deletes_payload_and_retry_cannot_resurrect_it(self):
        self.put()
        for _ in range(2):
            self.store.acknowledge(self.box["id"], self.identifier, self.box["readToken"])
        self.assertEqual(self.store.list(self.box["id"], self.box["readToken"]), [])
        self.assertFalse(self.put())
        with self.assertRaises(MailboxError) as problem:
            self.store.get(self.box["id"], self.identifier, self.box["readToken"])
        self.assertEqual(problem.exception.status, 404)
        with sqlite3.connect(self.config.db) as db:
            self.assertEqual(db.execute("SELECT count(*) FROM messages").fetchone()[0], 0)

    def test_expiry_sweep_removes_queued_blob(self):
        self.put()
        with sqlite3.connect(self.config.db) as db:
            db.execute("UPDATE messages SET expires=?", (time.time() - 1,))
        self.store.sweep()
        self.assertEqual(self.store.list(self.box["id"], self.box["readToken"]), [])

    def test_ttl_cannot_exceed_one_day(self):
        for ttl in (0, -1, MAX_TTL + 1):
            with self.assertRaises(MailboxError) as problem:
                self.put(ttl=ttl)
            self.assertEqual(problem.exception.status, 400)

    def test_size_and_storage_quotas_enforced(self):
        with self.assertRaises(MailboxError) as problem:
            self.put(b"x" * 1025)
        self.assertEqual(problem.exception.status, 413)
        self.put(b"x" * 1024)
        self.put(b"y" * 1024, str(uuid.uuid4()))
        with self.assertRaises(MailboxError) as problem:
            self.put(b"z", str(uuid.uuid4()))
        self.assertEqual(problem.exception.status, 507)

    def test_tombstones_count_toward_mailbox_quota(self):
        for _ in range(4):
            identifier = str(uuid.uuid4())
            self.put(identifier=identifier)
            self.store.acknowledge(self.box["id"], identifier, self.box["readToken"])
        with self.assertRaises(MailboxError) as problem:
            self.put(identifier=str(uuid.uuid4()))
        self.assertEqual(problem.exception.status, 507)

    def test_restart_preserves_queue_and_only_hashes_capabilities(self):
        self.put()
        resumed = Mailboxes(self.config)
        self.assertEqual(resumed.get(self.box["id"], self.identifier, self.box["readToken"]), self.payload)
        raw = Path(self.config.db).read_bytes()
        self.assertNotIn(self.box["readToken"].encode(), raw)
        self.assertNotIn(self.box["dropToken"].encode(), raw)

    def test_delete_mailbox_revokes_tokens_and_removes_messages(self):
        self.put()
        self.store.delete(self.box["id"], self.box["readToken"])
        with self.assertRaises(MailboxError) as problem:
            self.store.list(self.box["id"], self.box["readToken"])
        self.assertEqual(problem.exception.status, 401)
        with sqlite3.connect(self.config.db) as db:
            self.assertEqual(db.execute("SELECT count(*) FROM messages").fetchone()[0], 0)

    def test_registration_requires_host_key_and_capacity(self):
        with self.assertRaises(MailboxError):
            self.store.create(secrets.token_urlsafe(32))
        for _ in range(4):
            self.store.create(self.key)
        with self.assertRaises(MailboxError) as problem:
            self.store.create(self.key)
        self.assertEqual(problem.exception.status, 507)

    def test_http_end_to_end_and_headers(self):
        server = Server(("127.0.0.1", 0), self.store)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        def request(method, path, token, body=None, extra=None):
            connection = http.client.HTTPConnection("127.0.0.1", server.server_port, timeout=5)
            headers = {"Authorization": "Bearer " + token}
            headers.update(extra or {})
            connection.request(method, path, body=body, headers=headers)
            response = connection.getresponse()
            result = response.status, response.read(), dict(response.getheaders())
            connection.close()
            return result
        try:
            base = f"/v1/mailboxes/{self.box['id']}/messages"
            status, _, headers = request("POST", base + "/" + self.identifier, self.box["dropToken"], self.payload,
                                         {"X-Pixli-TTL": "60"})
            self.assertEqual(status, 201)
            self.assertEqual(headers["Cache-Control"], "no-store")
            status, data, _ = request("GET", base, self.box["readToken"])
            self.assertEqual(status, 200)
            self.assertEqual(json.loads(data)["messages"][0]["id"], self.identifier)
            status, data, _ = request("GET", base + "/" + self.identifier, self.box["readToken"])
            self.assertEqual((status, data), (200, self.payload))
            status, _, _ = request("DELETE", base + "/" + self.identifier, self.box["readToken"])
            self.assertEqual(status, 204)
            status, _, _ = request("GET", base + "/" + self.identifier, self.box["readToken"])
            self.assertEqual(status, 404)
            status, _, _ = request("GET", base, self.box["dropToken"])
            self.assertEqual(status, 401)
        finally:
            server.shutdown()
            server.server_close()
            thread.join(timeout=2)

    def test_rate_limiter_bounded(self):
        limiter = RateLimiter(capacity=2, refill=0)
        self.assertTrue(limiter.allow("same"))
        self.assertTrue(limiter.allow("same"))
        self.assertFalse(limiter.allow("same"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
