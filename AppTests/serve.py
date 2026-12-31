"""Serves the test pages. /slow never answers in time, so tests can look at a page that is still on its way."""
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
        super().do_GET()


folder = pathlib.Path(__file__).parent / "Site"
http.server.ThreadingHTTPServer(("127.0.0.1", 8080), functools.partial(Handler, directory=folder)).serve_forever()
