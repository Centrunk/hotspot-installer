#!/usr/bin/env python3
"""HTTPS fake of myCTRS for the installer tests (127.0.0.1 only).

Usage: fake_ctrs.py STATE_DIR PORT. Every response is read from STATE_DIR at
request time, so tests change behaviour by writing files:
  cert.pem, key.pem    server certificate for localhost
  config.zip           body of the device download
  token                optional: sent as X-Site-Agent-Token on the download
  netbird_key          optional: sent as X-Netbird-Setup-Key on the download
  register_status      optional: HTTP status for POST /api/device/register/
  manifest.json        optional: GET /api/agent/manifest.json (404 when absent)
  bin/<name>           optional: GET /api/agent/bin/<name>
  raw/<path>           GET /raw/<path> (stands in for raw.githubusercontent.com)
  requests.log         "METHOD PATH" appended for every request
"""
import json
import os
import ssl
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

STATE = sys.argv[1]
PORT = int(sys.argv[2])


def read(name):
    if ".." in name.split("/"):
        return None
    try:
        with open(os.path.join(STATE, name), "rb") as f:
            return f.read()
    except (FileNotFoundError, IsADirectoryError, NotADirectoryError):
        return None


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def _log(self):
        with open(os.path.join(STATE, "requests.log"), "a") as f:
            f.write(f"{self.command} {self.path}\n")

    def _send(self, status, body=b"", ctype="application/octet-stream", headers=None):
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        for key, value in (headers or {}).items():
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        self._log()
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length) if length else b""
        if self.path != "/api/device/register/":
            return self._send(404)
        status = read("register_status")
        if status is not None:
            return self._send(int(status.decode().strip()), b"{}", "application/json")
        payload = {
            "user_code": "TEST-CODE",
            "device_secret": "0" * 32,
            "verification_url_complete": "https://localhost/device/?code=TEST-CODE",
            "poll_interval": 1,
            "claimed": b"claim_token" in body,
        }
        return self._send(200, json.dumps(payload).encode(), "application/json")

    def do_GET(self):
        self._log()
        path = self.path
        if path.startswith("/api/device/poll/"):
            return self._send(200, b'{"status": "authorized"}', "application/json")
        if path.startswith("/api/device/download/"):
            headers = {}
            for name, header in (("token", "X-Site-Agent-Token"), ("netbird_key", "X-Netbird-Setup-Key")):
                value = read(name)
                if value is not None:
                    headers[header] = value.decode().strip()
            return self._send(200, read("config.zip") or b"", "application/zip", headers)
        if path == "/api/agent/manifest.json":
            data = read("manifest.json")
        elif path.startswith("/api/agent/bin/"):
            data = read("bin/" + path[len("/api/agent/bin/"):])
        elif path.startswith("/raw/"):
            data = read("raw/" + path[len("/raw/"):])
        else:
            data = None
        if data is None:
            return self._send(404, b"not found", "text/plain")
        return self._send(200, data)


context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(os.path.join(STATE, "cert.pem"), os.path.join(STATE, "key.pem"))
server = HTTPServer(("127.0.0.1", PORT), Handler)
server.socket = context.wrap_socket(server.socket, server_side=True)
server.serve_forever()
