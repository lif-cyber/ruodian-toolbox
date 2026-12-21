#!/usr/bin/env python3
"""Mock HTTP snapshot server for RuoDianToolbox CI smoke tests.

Supports HTTP Basic / Digest auth and only serves the configured snapshot path.
"""
import argparse
import base64
import hashlib
import os
import re
import socketserver
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse


class SnapshotHTTPServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True
    request_queue_size = 32

    def server_bind(self):
        # 跳过 HTTPServer.server_bind 里的 socket.getfqdn()：
        # macOS/CI 上反向解析 127.0.0.1 可能卡住数秒，导致 mock 还没开始监听就超时。
        socketserver.TCPServer.server_bind(self)
        host, port = self.server_address[:2]
        self.server_name = str(host)
        self.server_port = port

ARGS = None
FIXTURE = b""
NONCE = "mocknonce20261221"
REALM = "mockcam"


def md5(s: str) -> str:
    return hashlib.md5(s.encode("utf-8")).hexdigest()


def log(msg: str) -> None:
    print(f"[{time.strftime('%H:%M:%S')}] {msg}", flush=True)


def parse_digest(header: str) -> dict:
    out = {}
    for m in re.finditer(r'([A-Za-z0-9_-]+)\s*=\s*(?:"([^"]*)"|([^,\s]*))', header):
        out[m.group(1).lower()] = m.group(2) if m.group(2) is not None else m.group(3)
    return out


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        pass

    def send_body(self, status: int, body: bytes, ctype: str, extra_headers=None):
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        for k, v in (extra_headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        try:
            self.wfile.write(body)
        except BrokenPipeError:
            pass

    def do_GET(self):
        parsed = urlparse(self.path)
        path = parsed.path
        full_path = path + (("?" + parsed.query) if parsed.query else "")
        auth_header = self.headers.get("Authorization", "")
        auth_kind = "none"
        if auth_header.lower().startswith("basic"):
            auth_kind = "basic"
        elif auth_header.lower().startswith("digest"):
            auth_kind = "digest"
        log(f"SNAP_REQ path={full_path} auth={auth_kind} remote={self.client_address[0]}")

        if path != ARGS.path:
            log(f"SNAP_404 path={full_path}")
            self.send_body(404, b"<html><body>404 Not Found</body></html>", "text/html; charset=utf-8")
            return

        if ARGS.auth == "none":
            self.send_fixture("none", "anonymous")
            return

        if ARGS.auth == "basic":
            if not auth_header.lower().startswith("basic "):
                log(f"SNAP_AUTH_CHALLENGE path={full_path} scheme=basic")
                self.send_body(401, b"Unauthorized", "text/plain", {"WWW-Authenticate": f'Basic realm="{REALM}"'})
                return
            try:
                raw = base64.b64decode(auth_header.split(" ", 1)[1].strip()).decode("utf-8")
                user, pwd = raw.split(":", 1)
            except Exception:
                user, pwd = "", ""
            if user == ARGS.user and pwd == ARGS.password:
                log(f"SNAP_LOGIN_OK user={user} auth=basic path={full_path}")
                self.send_fixture("basic", user)
            else:
                log(f"SNAP_AUTH_FAIL user={user} auth=basic path={full_path}")
                self.send_body(401, b"Unauthorized", "text/plain", {"WWW-Authenticate": f'Basic realm="{REALM}"'})
            return

        if ARGS.auth == "digest":
            if not auth_header.lower().startswith("digest "):
                log(f"SNAP_AUTH_CHALLENGE path={full_path} scheme=digest")
                challenge = (
                    f'Digest realm="{REALM}", nonce="{NONCE}", qop="auth", '
                    f'algorithm=MD5, opaque="mockopaque"'
                )
                self.send_body(401, b"Unauthorized", "text/plain", {"WWW-Authenticate": challenge})
                return
            p = parse_digest(auth_header[7:].strip())
            user = p.get("username", "")
            uri = p.get("uri", "")
            nc = p.get("nc", "")
            cnonce = p.get("cnonce", "")
            qop = p.get("qop", "")
            if uri != full_path:
                log(f"SNAP_AUTH_FAIL user={user} auth=digest reason=uri uri={uri} expected={full_path}")
                self.send_body(401, b"Unauthorized", "text/plain", {"WWW-Authenticate": f'Digest realm="{REALM}", nonce="{NONCE}", qop="auth"'})
                return
            ha1 = md5(f"{ARGS.user}:{REALM}:{ARGS.password}")
            ha2 = md5(f"GET:{uri}")
            if qop:
                expected = md5(f"{ha1}:{NONCE}:{nc}:{cnonce}:{qop}:{ha2}")
            else:
                expected = md5(f"{ha1}:{NONCE}:{ha2}")
            if user == ARGS.user and p.get("response") == expected:
                log(f"SNAP_LOGIN_OK user={user} auth=digest path={full_path}")
                self.send_fixture("digest", user)
            else:
                log(f"SNAP_AUTH_FAIL user={user} auth=digest path={full_path}")
                self.send_body(401, b"Unauthorized", "text/plain", {"WWW-Authenticate": f'Digest realm="{REALM}", nonce="{NONCE}", qop="auth"'})
            return

        self.send_body(400, b"bad auth mode", "text/plain")

    def send_fixture(self, auth: str, user: str):
        log(f"SNAP_SERVE path={urlparse(self.path).path} auth={auth} user={user} bytes={len(FIXTURE)}")
        self.send_body(200, FIXTURE, "image/jpeg")


def main():
    global ARGS, FIXTURE
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=18092)
    ap.add_argument("--auth", choices=["none", "basic", "digest"], default="basic")
    ap.add_argument("--user", default="admin")
    ap.add_argument("--pass", dest="password", default="12345")
    ap.add_argument("--path", default="/ISAPI/Streaming/channels/101/picture")
    ap.add_argument("--fixture", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixture.jpg"))
    ARGS = ap.parse_args()
    with open(ARGS.fixture, "rb") as f:
        FIXTURE = f.read()
    if not FIXTURE.startswith(b"\xff\xd8\xff"):
        print(f"fixture is not JPEG: {ARGS.fixture}", file=sys.stderr)
        sys.exit(2)
    srv = SnapshotHTTPServer(("127.0.0.1", ARGS.port), Handler)
    log(f"MOCK_SNAPSHOT_START port={ARGS.port} auth={ARGS.auth} path={ARGS.path} fixture={len(FIXTURE)}B user={ARGS.user}")
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        srv.server_close()


if __name__ == "__main__":
    main()