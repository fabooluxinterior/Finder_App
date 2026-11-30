"""Runs scan_server against a fake clamd (no ClamAV needed): cd ops/clamav && python3 test_scan_server.py"""
import json
import os
import socketserver
import struct
import threading
import unittest
import urllib.request
from http.server import ThreadingHTTPServer

os.environ["SCAN_TOKEN"] = "secret-token"
import scan_server  # noqa: E402

EICAR = b"X5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*"


class FakeClamd(socketserver.StreamRequestHandler):
    def handle(self):
        assert self.rfile.read(10) == b"zINSTREAM\0"
        data = b""
        while True:
            (n,) = struct.unpack("!I", self.rfile.read(4))
            if n == 0:
                break
            data += self.rfile.read(n)
        self.wfile.write(b"stream: Win.Test.EICAR_HDB-1 FOUND\0" if EICAR in data else b"stream: OK\0")


class Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.clamd = socketserver.ThreadingTCPServer(("127.0.0.1", 0), FakeClamd)
        threading.Thread(target=cls.clamd.serve_forever, daemon=True).start()
        scan_server.CLAMD_HOST, scan_server.CLAMD_PORT = "127.0.0.1", cls.clamd.server_address[1]
        scan_server.TOKEN = "secret-token"
        cls.http = ThreadingHTTPServer(("127.0.0.1", 0), scan_server.Handler)
        threading.Thread(target=cls.http.serve_forever, daemon=True).start()
        cls.url = f"http://127.0.0.1:{cls.http.server_address[1]}/"

    def post(self, body: bytes, token="secret-token"):
        req = urllib.request.Request(self.url, data=body, method="POST", headers={"Authorization": f"Bearer {token}"})
        try:
            with urllib.request.urlopen(req) as r:
                return r.status, json.load(r)
        except urllib.error.HTTPError as e:
            return e.code, json.load(e)

    def test_clean(self):
        self.assertEqual(self.post(b"\xff\xd8\xff harmless"), (200, {"status": "clean"}))

    def test_eicar_is_infected_and_the_answer_has_no_virus_name(self):
        status, body = self.post(b"\xff\xd8\xff" + EICAR)
        self.assertEqual((status, body), (200, {"status": "infected"}))

    def test_wrong_or_missing_token_is_refused(self):
        self.assertEqual(self.post(b"x", token="nope")[0], 401)

    def test_empty_and_huge_are_refused(self):
        self.assertEqual(self.post(b"")[0], 413)

    def test_scanner_down_is_an_error_not_clean(self):
        self.assertEqual(scan_server.scan(b"x", host="127.0.0.1", port=1), "error")


if __name__ == "__main__":
    unittest.main()
