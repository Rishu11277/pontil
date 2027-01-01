"""Serves the test pages. /slow never answers in time, so tests can look at a page that is still on its way. /parts is a
file that arrives slowly and can be continued in the middle."""
import functools
import http.server
import pathlib
import time


class Handler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith("/slow"):
            time.sleep(25)
        if self.path.startswith("/untitled"):
            body = b"<!doctype html><p>No title here"
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path.startswith("/agent-name"):
            # What the browser calls itself, as the server hears it.
            body = f"<!doctype html><title>Agent</title><p>{self.headers.get('User-Agent', '')}".encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path.startswith("/parts"):
            return self.send_parts(bytes(range(256)) * 12_288)
        super().do_GET()

    def send_parts(self, body):
        start = int(self.headers.get("Range", "bytes=0-").split("=")[1].split("-")[0])
        self.send_response(206 if start else 200)
        if start:
            self.send_header("Content-Range", f"bytes {start}-{len(body) - 1}/{len(body)}")
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Content-Disposition", 'attachment; filename="glass.bin"')
        self.send_header("Content-Length", str(len(body) - start))
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("ETag", '"glass-1"')
        self.end_headers()
        try:
            for index in range(start, len(body), 65_536):
                self.wfile.write(body[index:index + 65_536])
                time.sleep(0.04)
        except (BrokenPipeError, ConnectionResetError):
            pass


folder = pathlib.Path(__file__).parent / "Site"
http.server.ThreadingHTTPServer(("127.0.0.1", 8080), functools.partial(Handler, directory=folder)).serve_forever()
