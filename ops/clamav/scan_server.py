"""Tiny HTTPS-fronted scanner for Vouby uploads: POST raw bytes, get {"status": "clean" | "infected" | "error"}.

It talks to a local clamd (ClamAV) over its INSTREAM protocol. The bearer token (SCAN_TOKEN) is the only way in; the
answer never contains the virus name or any clamd text, and the bytes are never written to disk or logged.
Run behind TLS (the compose file puts Caddy in front) and give the same token to the edge functions as CLAMAV_TOKEN.
"""
import hmac
import json
import os
import socket
import struct
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

CLAMD_HOST = os.environ.get("CLAMD_HOST", "clamav")
CLAMD_PORT = int(os.environ.get("CLAMD_PORT", "3310"))
TOKEN = os.environ.get("SCAN_TOKEN", "")
MAX_BYTES = int(os.environ.get("SCAN_MAX_BYTES", str(8 * 1024 * 1024)))


def scan(data: bytes, host: str | None = None, port: int | None = None) -> str:
    """Returns 'clean', 'infected' or 'error' using clamd's INSTREAM command."""
    try:
        with socket.create_connection((host or CLAMD_HOST, port or CLAMD_PORT), timeout=15) as s:
            s.sendall(b"zINSTREAM\0")
            for i in range(0, len(data), 64 * 1024):
                chunk = data[i : i + 64 * 1024]
                s.sendall(struct.pack("!I", len(chunk)) + chunk)
            s.sendall(struct.pack("!I", 0))
            answer = s.makefile("rb").read(512).decode("latin1", "replace").strip("\0\n ")
    except OSError:
        return "error"
    if answer.endswith("OK"):
        return "clean"
    if answer.endswith("FOUND"):
        return "infected"
    return "error"


class Handler(BaseHTTPRequestHandler):
    def _send(self, status: int, body: dict) -> None:
        raw = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self) -> None:  # health check for the platform
        self._send(200, {"ok": True})

    def do_POST(self) -> None:
        got = self.headers.get("Authorization", "")
        if not TOKEN or not hmac.compare_digest(got, f"Bearer {TOKEN}"):
            return self._send(401, {"status": "error"})
        try:
            n = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            n = 0
        if n <= 0 or n > MAX_BYTES:
            return self._send(413, {"status": "error"})
        self._send(200, {"status": scan(self.rfile.read(n))})

    def log_message(self, *args) -> None:  # no request logging: nothing about uploads is recorded
        pass


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("PORT", "8080"))), Handler).serve_forever()
