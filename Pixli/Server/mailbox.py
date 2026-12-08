#!/usr/bin/env python3
"""Pixli ciphertext mailbox. TLS must terminate at the supplied reverse proxy."""
from __future__ import annotations

import hashlib
import hmac
import json
import os
import re
import secrets
import sqlite3
import threading
import time
from contextlib import contextmanager
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

VERSION = 1
ID_PATTERN = re.compile(r"^[A-Za-z0-9_-]{43}$")
MESSAGE_PATTERN = re.compile(r"^[0-9a-fA-F-]{36}$")
MAX_TTL = 24 * 60 * 60


@dataclass(frozen=True)
class Config:
    db: str
    registration_token: str
    max_blob: int = 32 * 1024 * 1024 + 65
    max_mailbox_bytes: int = 128 * 1024 * 1024
    max_total_bytes: int = 1024 * 1024 * 1024
    max_mailboxes: int = 1000
    max_messages: int = 1000

    def __post_init__(self):
        if len(self.registration_token) < 32:
            raise ValueError("PIXLI_REGISTRATION_TOKEN must contain at least 32 random characters")


def digest(value: str) -> bytes:
    return hashlib.sha256(value.encode("utf-8")).digest()


class MailboxError(Exception):
    def __init__(self, status: int, message: str):
        self.status, self.message = status, message
        super().__init__(message)


class Mailboxes:
    def __init__(self, config: Config):
        self.config = config
        path = Path(config.db)
        path.parent.mkdir(parents=True, exist_ok=True)
        self.lock = threading.RLock()
        with self.transaction() as db:
            db.executescript("""
                CREATE TABLE IF NOT EXISTS mailboxes (
                    id TEXT PRIMARY KEY, read_hash BLOB NOT NULL,
                    write_hash BLOB NOT NULL, created REAL NOT NULL
                );
                CREATE TABLE IF NOT EXISTS messages (
                    mailbox TEXT NOT NULL REFERENCES mailboxes(id) ON DELETE CASCADE,
                    id TEXT NOT NULL, payload BLOB NOT NULL, digest BLOB NOT NULL,
                    expires REAL NOT NULL, created REAL NOT NULL,
                    PRIMARY KEY(mailbox, id)
                );
                CREATE TABLE IF NOT EXISTS tombstones (
                    mailbox TEXT NOT NULL REFERENCES mailboxes(id) ON DELETE CASCADE,
                    id TEXT NOT NULL, digest BLOB NOT NULL, expires REAL NOT NULL,
                    PRIMARY KEY(mailbox, id)
                );
                CREATE INDEX IF NOT EXISTS messages_expiry ON messages(expires);
                CREATE INDEX IF NOT EXISTS tombstones_expiry ON tombstones(expires);
            """)
        os.chmod(path, 0o600)

    @contextmanager
    def transaction(self):
        with self.lock:
            connection = sqlite3.connect(self.config.db, timeout=10)
            connection.execute("PRAGMA foreign_keys=ON")
            connection.execute("PRAGMA secure_delete=ON")
            connection.execute("PRAGMA journal_mode=DELETE")
            try:
                with connection:
                    yield connection
            finally:
                connection.close()

    def clean(self, db, now: float):
        db.execute("DELETE FROM messages WHERE expires <= ?", (now,))
        db.execute("DELETE FROM tombstones WHERE expires <= ?", (now,))

    def authorize(self, db, mailbox: str, token: str, write: bool = False):
        column = "write_hash" if write else "read_hash"
        row = db.execute(f"SELECT {column} FROM mailboxes WHERE id=?", (mailbox,)).fetchone()
        expected = row[0] if row else bytes(32)
        valid = hmac.compare_digest(expected, digest(token))
        if not row or not valid:
            raise MailboxError(401, "Unauthorized")

    def check_access(self, mailbox: str, token: str, write: bool):
        with self.transaction() as db:
            self.authorize(db, mailbox, token, write)

    def create(self, token: str):
        if not hmac.compare_digest(digest(token), digest(self.config.registration_token)):
            raise MailboxError(401, "Unauthorized")
        identifier, read_token, write_token = (secrets.token_urlsafe(32) for _ in range(3))
        with self.transaction() as db:
            if db.execute("SELECT COUNT(*) FROM mailboxes").fetchone()[0] >= self.config.max_mailboxes:
                raise MailboxError(507, "Mailbox capacity reached")
            db.execute("INSERT INTO mailboxes VALUES (?,?,?,?)",
                       (identifier, digest(read_token), digest(write_token), time.time()))
        return {"id": identifier, "readToken": read_token, "dropToken": write_token,
                "maxBytes": self.config.max_blob, "maxTTL": MAX_TTL}

    def put(self, mailbox: str, message: str, token: str, payload: bytes, ttl: int):
        if not payload or len(payload) > self.config.max_blob:
            raise MailboxError(413, "Payload exceeds limit")
        if not 1 <= ttl <= MAX_TTL:
            raise MailboxError(400, "TTL must be between 1 and 86400 seconds")
        checksum, now = hashlib.sha256(payload).digest(), time.time()
        with self.transaction() as db:
            self.authorize(db, mailbox, token, True)
            self.clean(db, now)
            previous = db.execute("SELECT digest FROM messages WHERE mailbox=? AND id=? UNION ALL "
                                  "SELECT digest FROM tombstones WHERE mailbox=? AND id=?",
                                  (mailbox, message, mailbox, message)).fetchone()
            if previous:
                if not hmac.compare_digest(previous[0], checksum):
                    raise MailboxError(409, "Message identifier already used")
                return False
            mailbox_size, count = db.execute("SELECT COALESCE(SUM(length(payload)),0),COUNT(*) "
                                             "FROM messages WHERE mailbox=?", (mailbox,)).fetchone()
            count += db.execute("SELECT COUNT(*) FROM tombstones WHERE mailbox=?", (mailbox,)).fetchone()[0]
            total = db.execute("SELECT COALESCE(SUM(length(payload)),0) FROM messages").fetchone()[0]
            if (mailbox_size + len(payload) > self.config.max_mailbox_bytes or
                    total + len(payload) > self.config.max_total_bytes or count >= self.config.max_messages):
                raise MailboxError(507, "Mailbox capacity reached")
            db.execute("INSERT INTO messages VALUES (?,?,?,?,?,?)",
                       (mailbox, message, payload, checksum, now + ttl, now))
        return True

    def list(self, mailbox: str, token: str):
        with self.transaction() as db:
            self.authorize(db, mailbox, token)
            self.clean(db, time.time())
            return [{"id": row[0], "bytes": row[1], "expiresAt": row[2]} for row in
                    db.execute("SELECT id,length(payload),expires FROM messages WHERE mailbox=? "
                               "ORDER BY created LIMIT 100", (mailbox,))]

    def get(self, mailbox: str, message: str, token: str):
        with self.transaction() as db:
            self.authorize(db, mailbox, token)
            self.clean(db, time.time())
            row = db.execute("SELECT payload FROM messages WHERE mailbox=? AND id=?", (mailbox, message)).fetchone()
            if not row:
                raise MailboxError(404, "Message unavailable")
            return row[0]

    def acknowledge(self, mailbox: str, message: str, token: str):
        with self.transaction() as db:
            self.authorize(db, mailbox, token)
            self.clean(db, time.time())
            row = db.execute("SELECT digest,expires FROM messages WHERE mailbox=? AND id=?", (mailbox, message)).fetchone()
            if row:
                db.execute("INSERT OR REPLACE INTO tombstones VALUES (?,?,?,?)", (mailbox, message, *row))
                db.execute("DELETE FROM messages WHERE mailbox=? AND id=?", (mailbox, message))

    def delete(self, mailbox: str, token: str):
        with self.transaction() as db:
            self.authorize(db, mailbox, token)
            db.execute("DELETE FROM mailboxes WHERE id=?", (mailbox,))

    def sweep(self):
        with self.transaction() as db:
            self.clean(db, time.time())


class RateLimiter:
    """Bounded token buckets, both source address and capability are checked."""
    def __init__(self, capacity=180, refill=3.0):
        self.capacity, self.refill = capacity, refill
        self.lock = threading.Lock()
        self.buckets = {}

    def allow(self, key):
        now = time.monotonic()
        with self.lock:
            if len(self.buckets) >= 4096 and key not in self.buckets:
                stale = [k for k, (_, stamp) in self.buckets.items() if now - stamp > 120]
                for k in stale:
                    self.buckets.pop(k, None)
                if len(self.buckets) >= 4096:
                    return False
            amount, last = self.buckets.get(key, (self.capacity, now))
            amount = min(self.capacity, amount + (now - last) * self.refill)
            allowed = amount >= 1
            self.buckets[key] = (amount - 1 if allowed else amount, now)
            return allowed


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "PixliMailbox/1"
    sys_version = ""

    def log_message(self, *_):
        pass  # Never log paths, identifiers, credentials, or ciphertext.

    def setup(self):
        super().setup()
        self.connection.settimeout(30)

    def respond(self, status, value=None, binary=False):
        data = value if binary else (json.dumps(value, separators=(",", ":")).encode() if value is not None else b"")
        self.send_response(status)
        self.send_header("Content-Type", "application/octet-stream" if binary else "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True
        if data:
            self.wfile.write(data)

    def bearer(self):
        value = self.headers.get("Authorization", "")
        if not value.startswith("Bearer ") or not 32 <= len(value[7:]) <= 256:
            raise MailboxError(401, "Unauthorized")
        return value[7:]

    def handle_api(self):
        path = urlsplit(self.path)
        if path.query or path.fragment:
            raise MailboxError(400, "Queries are not supported")
        if not self.server.limiter.allow(("ip", self.client_address[0])):
            raise MailboxError(429, "Too many requests")
        if self.command == "GET" and path.path == "/health":
            return self.respond(200, {"ok": True, "protocol": VERSION})
        token = self.bearer()
        if not self.server.limiter.allow(("token", digest(token))):
            raise MailboxError(429, "Too many requests")
        if self.headers.get("Transfer-Encoding"):
            raise MailboxError(400, "Chunked requests are not supported")
        if self.command == "POST" and path.path == "/v1/mailboxes":
            if self.headers.get("Content-Length", "0") not in ("0",):
                raise MailboxError(400, "No request body expected")
            return self.respond(201, self.server.store.create(token))
        parts = path.path.split("/")
        if len(parts) not in (4, 5, 6) or parts[:3] != ["", "v1", "mailboxes"] or not ID_PATTERN.fullmatch(parts[3]):
            raise MailboxError(404, "Not found")
        mailbox = parts[3]
        if len(parts) == 4 and self.command == "DELETE":
            self.server.store.delete(mailbox, token)
            return self.respond(204)
        if len(parts) < 5 or parts[4] != "messages":
            raise MailboxError(404, "Not found")
        if len(parts) == 5 and self.command == "GET":
            return self.respond(200, {"messages": self.server.store.list(mailbox, token)})
        if len(parts) != 6 or not MESSAGE_PATTERN.fullmatch(parts[5]):
            raise MailboxError(404, "Not found")
        message = parts[5].lower()
        if self.command == "POST":
            self.server.store.check_access(mailbox, token, True)
            try:
                length = int(self.headers.get("Content-Length", ""))
                ttl = int(self.headers.get("X-Pixli-TTL", str(MAX_TTL)))
            except ValueError:
                raise MailboxError(400, "Valid content length and TTL required")
            if not 1 <= length <= self.server.store.config.max_blob:
                raise MailboxError(413, "Payload exceeds limit")
            if not 1 <= ttl <= MAX_TTL:
                raise MailboxError(400, "TTL out of range")
            payload = self.rfile.read(length)
            if len(payload) != length:
                raise MailboxError(400, "Incomplete body")
            created = self.server.store.put(mailbox, message, token, payload, ttl)
            return self.respond(201 if created else 200, {"accepted": True})
        if self.command == "GET":
            return self.respond(200, self.server.store.get(mailbox, message, token), True)
        if self.command == "DELETE":
            self.server.store.acknowledge(mailbox, message, token)
            return self.respond(204)
        raise MailboxError(405, "Method not allowed")

    def dispatch(self):
        try:
            self.handle_api()
        except MailboxError as error:
            self.respond(error.status, {"error": error.message})
        except (BrokenPipeError, ConnectionResetError, TimeoutError):
            self.close_connection = True
        except (sqlite3.Error, OSError, ValueError):
            self.respond(503, {"error": "Temporarily unavailable"})

    do_GET = dispatch
    do_POST = dispatch
    do_DELETE = dispatch
    do_PUT = dispatch
    do_PATCH = dispatch


class Server(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, address, store):
        super().__init__(address, Handler)
        self.store, self.limiter = store, RateLimiter()
        self.slots = threading.BoundedSemaphore(8)

    def process_request(self, request, client_address):
        if not self.slots.acquire(blocking=False):
            request.close()
            return
        try:
            super().process_request(request, client_address)
        except Exception:
            self.slots.release()
            raise

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self.slots.release()

    def handle_error(self, *_):
        pass


def main():
    config = Config(os.environ.get("PIXLI_DB", "data/mailbox.sqlite3"),
                    os.environ.get("PIXLI_REGISTRATION_TOKEN", ""))
    store = Mailboxes(config)
    server = Server((os.environ.get("PIXLI_BIND", "127.0.0.1"), int(os.environ.get("PIXLI_PORT", "8080"))), store)
    stop = threading.Event()

    def clean_expired():
        while not stop.wait(60):
            try:
                store.sweep()
            except (sqlite3.Error, OSError):
                pass

    threading.Thread(target=clean_expired, daemon=True).start()
    try:
        server.serve_forever(poll_interval=0.5)
    except KeyboardInterrupt:
        pass
    finally:
        stop.set()
        server.server_close()


if __name__ == "__main__":
    main()
