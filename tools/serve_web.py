#!/usr/bin/env python
"""Serve the ANT WAR web export (build/web/) with cross-origin isolation.

Godot 4's threaded web build requires SharedArrayBuffer, which browsers only
expose to cross-origin-isolated documents. This wraps http.server and stamps
every response with COOP/COEP. .wasm is served as application/wasm.

    python tools/serve_web.py            # 127.0.0.1:8210, serves build/web/
"""
from __future__ import annotations

import http.server
import os
import socketserver
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "build", "web")
HOST = "127.0.0.1"
PORT = 8210

CONTENT_TYPES = {
    ".wasm": "application/wasm",
    ".js": "text/javascript",
    ".mjs": "text/javascript",
    ".html": "text/html",
    ".pck": "application/octet-stream",
    ".png": "image/png",
    ".ico": "image/x-icon",
}


class Handler(http.server.SimpleHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=ROOT, **kwargs)

    def guess_type(self, path):
        ext = os.path.splitext(path)[1].lower()
        if ext in CONTENT_TYPES:
            return CONTENT_TYPES[ext]
        return super().guess_type(path)

    def end_headers(self):
        self.send_header("Cross-Origin-Opener-Policy", "same-origin")
        self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
        self.send_header("Cross-Origin-Resource-Policy", "cross-origin")
        self.send_header("Cache-Control", "no-store")
        super().end_headers()


def main() -> int:
    if not os.path.isfile(os.path.join(ROOT, "index.html")):
        print(f"ERROR: no index.html under {os.path.abspath(ROOT)} — export first", file=sys.stderr)
        return 2
    socketserver.TCPServer.allow_reuse_address = True
    with socketserver.ThreadingTCPServer((HOST, PORT), Handler) as httpd:
        print(f"serving {os.path.abspath(ROOT)} at http://{HOST}:{PORT}/ (COOP/COEP on)")
        try:
            httpd.serve_forever()
        except KeyboardInterrupt:
            pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
