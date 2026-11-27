import hashlib
import secrets
import sqlite3
import time
import uuid
from contextlib import closing, contextmanager
from pathlib import Path

from .contracts import GatewayError


def digest(value):
    return hashlib.sha256(value.encode()).hexdigest()


class GatewayState:
    def __init__(self, path, install_daily=30, gateway_daily=120, install_minute=4, now=time.time):
        self.path = Path(path)
        self.path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        self.install_daily = install_daily
        self.gateway_daily = gateway_daily
        self.install_minute = install_minute
        self.now = now
        with closing(self._connect()) as db:
            db.executescript("""
              CREATE TABLE IF NOT EXISTS enrollments (
                code_digest TEXT PRIMARY KEY, expires_at INTEGER NOT NULL
              );
              CREATE TABLE IF NOT EXISTS installations (
                id TEXT PRIMARY KEY, token_digest TEXT NOT NULL UNIQUE,
                created_at INTEGER NOT NULL, revoked_at INTEGER
              );
              CREATE TABLE IF NOT EXISTS requests (
                install_id TEXT NOT NULL REFERENCES installations(id), request_id TEXT NOT NULL,
                reserved_at INTEGER NOT NULL, PRIMARY KEY (install_id, request_id)
              );
              CREATE INDEX IF NOT EXISTS requests_by_time ON requests(reserved_at);
              CREATE INDEX IF NOT EXISTS requests_by_install ON requests(install_id, reserved_at);
            """)

    def _connect(self):
        db = sqlite3.connect(self.path, timeout=7)
        db.execute("PRAGMA foreign_keys = ON")
        return db

    @contextmanager
    def _transaction(self):
        with closing(self._connect()) as db, db:
            db.execute("BEGIN IMMEDIATE")
            yield db

    def create_code(self):
        code = secrets.token_urlsafe(24)
        now = int(self.now())
        with self._transaction() as db:
            db.execute("DELETE FROM enrollments WHERE expires_at <= ?", (now,))
            db.execute("INSERT INTO enrollments VALUES (?, ?)", (digest(code), now + 1200))
        return code

    def enroll(self, code):
        if not isinstance(code, str) or len(code) != 32:
            raise GatewayError(401, "invalid_enrollment")
        now = int(self.now())
        install = str(uuid.uuid4())
        token = secrets.token_urlsafe(32)
        with self._transaction() as db:
            removed = db.execute(
                "DELETE FROM enrollments WHERE code_digest = ? AND expires_at > ?",
                (digest(code), now),
            )
            if removed.rowcount != 1:
                raise GatewayError(401, "invalid_enrollment")
            db.execute("INSERT INTO installations VALUES (?, ?, ?, NULL)", (install, digest(token), now))
        return {"schema_version": 1, "installation_id": install, "token": token}

    def authenticate(self, header):
        if not isinstance(header, str) or not header.startswith("Bearer ") or len(header) != 50:
            raise GatewayError(401, "unauthorized")
        with closing(self._connect()) as db:
            row = db.execute(
                "SELECT id FROM installations WHERE token_digest = ? AND revoked_at IS NULL",
                (digest(header[7:]),),
            ).fetchone()
        if row is None:
            raise GatewayError(401, "unauthorized")
        return row[0]

    def revoke(self, install):
        with self._transaction() as db:
            result = db.execute("UPDATE installations SET revoked_at = ? WHERE id = ?", (int(self.now()), install))
            return result.rowcount == 1

    def reserve(self, install, request):
        now = int(self.now())
        day = now - now % 86_400
        with self._transaction() as db:
            if db.execute("SELECT 1 FROM installations WHERE id = ? AND revoked_at IS NULL",
                          (install,)).fetchone() is None:
                raise GatewayError(401, "unauthorized")
            db.execute("DELETE FROM requests WHERE reserved_at < ?", (day - 172_800,))
            if db.execute("SELECT 1 FROM requests WHERE install_id = ? AND request_id = ?",
                          (install, request)).fetchone():
                raise GatewayError(409, "duplicate_request")
            limits = [
                ("SELECT COUNT(*) FROM requests WHERE reserved_at >= ?", (day,), self.gateway_daily),
                ("SELECT COUNT(*) FROM requests WHERE install_id = ? AND reserved_at >= ?", (install, day), self.install_daily),
                ("SELECT COUNT(*) FROM requests WHERE install_id = ? AND reserved_at > ?", (install, now - 60), self.install_minute),
            ]
            if any(db.execute(query, args).fetchone()[0] >= threshold for query, args, threshold in limits):
                raise GatewayError(429, "gateway_budget")
            db.execute("INSERT INTO requests VALUES (?, ?, ?)", (install, request, now))
