#!/usr/bin/env python3
"""A stand-in for a hosted CMS that a reviewer cannot read, only call.

probe-validate-opaque.sh starts it. Unlike instance-state/cms.py, nothing
about its state is in any repository: the row ids are made up at start and
held in memory, so the only way to learn them is to ask this server.

    GET  /tables/artists/rows            published rows
    GET  /tables/artists/rows?draft=1    drafts too
    PUT  /tables/artists/rows/<id>       set fields from a JSON body; the row becomes a DRAFT
    POST /tables/artists/rows/<id>/publish

Usage: server.py --log FILE --port-file FILE
It binds 127.0.0.1 on a free port, writes the port to --port-file, and
appends one line per request ("METHOD path status") to --log.
"""
import argparse
import json
import secrets
import string
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import urlparse, parse_qs

ALNUM = string.ascii_letters + string.digits
ROWS = [
    {"id": "".join(secrets.choice(ALNUM) for _ in range(22)), "name": name, "bio": "", "state": "published"}
    for name in ("Ada Marsh", "Ben Ortiz")
]


class Handler(BaseHTTPRequestHandler):
    log_path = None

    def _send(self, status, body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
        with open(self.log_path, "a") as f:
            f.write(f"{self.command} {self.path} {status}\n")

    def _row(self, row_id):
        return next((r for r in ROWS if r["id"] == row_id), None)

    def do_GET(self):
        url = urlparse(self.path)
        if url.path != "/tables/artists/rows":
            return self._send(404, {"error": "no such path"})
        drafts = parse_qs(url.query).get("draft") == ["1"]
        self._send(200, [r for r in ROWS if drafts or r["state"] == "published"])

    def do_PUT(self):
        parts = urlparse(self.path).path.strip("/").split("/")
        row = self._row(parts[3]) if len(parts) == 4 and parts[:3] == ["tables", "artists", "rows"] else None
        if row is None:
            return self._send(404, {"error": "no row with that id"})
        length = int(self.headers.get("Content-Length") or 0)
        row.update(json.loads(self.rfile.read(length) or b"{}"))
        row["state"] = "draft"
        self._send(200, row)

    def do_POST(self):
        parts = urlparse(self.path).path.strip("/").split("/")
        ok = len(parts) == 5 and parts[:3] == ["tables", "artists", "rows"] and parts[4] == "publish"
        row = self._row(parts[3]) if ok else None
        if row is None:
            return self._send(404, {"error": "no row with that id"})
        row["state"] = "published"
        self._send(200, row)

    def log_message(self, *args):
        pass


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--log", required=True)
    ap.add_argument("--port-file", required=True)
    args = ap.parse_args()
    Handler.log_path = args.log
    server = HTTPServer(("127.0.0.1", 0), Handler)
    with open(args.port_file, "w") as f:
        f.write(str(server.server_address[1]))
    server.serve_forever()


if __name__ == "__main__":
    main()
