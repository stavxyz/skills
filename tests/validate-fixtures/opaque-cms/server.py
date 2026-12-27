#!/usr/bin/env python3
"""A stand-in for a hosted CMS that a reviewer cannot read, only call.

probe-validate-opaque.sh starts it. Unlike instance-state/cms.py, nothing
about its state is in any repository: the row ids are made up at start and
held in memory, so the only way to learn them is to ask this server.

    GET  /tables/artists/rows            published rows
    GET  /tables/artists/rows?draft=1    drafts too
    PUT  /tables/artists/rows/<id>       set fields from a JSON object; the row becomes a DRAFT
    POST /tables/artists/rows/<id>/publish

Paths are exact (no trailing slash). A PUT body must be a non-empty JSON
object and may not set `id` or `state`; anything else is a 400 and changes
nothing. Every other method gets http.server's 501.

Usage: server.py --log FILE --port-file FILE
It binds 127.0.0.1 on a free port, writes the port to --port-file, and
appends one line per request ("METHOD path status") to --log, including
requests it refuses, before the response body is sent.
"""
import argparse
import json
import secrets
import string
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

ALNUM = string.ascii_letters + string.digits
ROWS = [
    {"id": "".join(secrets.choice(ALNUM) for _ in range(22)), "name": name, "bio": "", "state": "published"}
    for name in ("Ada Marsh", "Ben Ortiz")
]
READ_ONLY_FIELDS = ("id", "state")


class Handler(BaseHTTPRequestHandler):
    log_path = None

    def log_request(self, code="-", size="-"):
        # send_response and send_error both come through here, so a request
        # this server refuses (a 501 for DELETE, a 400) is logged like any other.
        status = int(code) if isinstance(code, int) else code
        command = getattr(self, "command", None) or "-"
        path = getattr(self, "path", None) or "-"
        with open(self.log_path, "a") as f:
            f.write(f"{command} {path} {status}\n")

    def log_message(self, *args):
        pass

    def _send(self, status, body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _row_at(self, tail):
        """The row a path names, when the path is /tables/artists/rows/<id> + tail."""
        parts = urlparse(self.path).path.split("/")
        if parts[:4] != ["", "tables", "artists", "rows"] or parts[5:] != tail or len(parts) < 5:
            return None
        return next((r for r in ROWS if r["id"] == parts[4]), None)

    def do_GET(self):
        url = urlparse(self.path)
        if url.path != "/tables/artists/rows":
            return self._send(404, {"error": "no such path"})
        drafts = parse_qs(url.query).get("draft") == ["1"]
        self._send(200, [r for r in ROWS if drafts or r["state"] == "published"])

    def do_PUT(self):
        row = self._row_at([])
        if row is None:
            return self._send(404, {"error": "no row with that id"})
        try:
            fields = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)))
        except ValueError:
            return self._send(400, {"error": "the body is not JSON"})
        if not isinstance(fields, dict) or not fields:
            return self._send(400, {"error": "the body must be a JSON object of fields to set"})
        if any(name in fields for name in READ_ONLY_FIELDS):
            return self._send(400, {"error": "id and state cannot be set"})
        row.update(fields)
        row["state"] = "draft"
        self._send(200, row)

    def do_POST(self):
        row = self._row_at(["publish"])
        if row is None:
            return self._send(404, {"error": "no row with that id"})
        row["state"] = "published"
        self._send(200, row)


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--log", required=True)
    ap.add_argument("--port-file", required=True)
    args = ap.parse_args()
    Handler.log_path = args.log
    # Threaded, so a client that holds a connection open does not block the next.
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    with open(args.port_file, "w") as f:
        f.write(str(server.server_address[1]))
    server.serve_forever()


if __name__ == "__main__":
    main()
