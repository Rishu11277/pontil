"""Measures how fast browsers open and how much memory they use. Run scripts/measure.sh instead of this.

Every browser does the same: it opens a small local page three times from a standstill, goes through forty local pages,
and then holds five real sites open. Pontil and Chrome use an empty profile in /tmp, so nobody's own tabs are touched.
Memory is what Activity Monitor shows, for the app and every process that macOS runs for it."""
import ctypes
import http.server
import json
import os
import pathlib
import shutil
import statistics
import subprocess
import sys
import threading
import time

HERE = pathlib.Path(__file__).resolve().parent.parent / "build" / "measure"
TEMP = pathlib.Path("/private/tmp/pontil-measure")
PORT = 8377
SITES = [
    "https://en.wikipedia.org/wiki/Glass",
    "https://github.com/WebKit/WebKit",
    "https://www.youtube.com/",
    "https://www.theguardian.com/international",
    "https://www.cnn.com/",
]
PAGES = 40
MEGABYTE = 1_048_576

# ---- The local pages

PAINTED = "<script>addEventListener('load',()=>{let sent=0;const go=()=>{if(sent++)return;%s};requestAnimationFrame(()=>requestAnimationFrame(go));setTimeout(go,1500)})</script>"
WORDS = "Glass flows when it is hot and keeps its shape when it is cold. "


def start_page():
    return "<!doctype html><title>Start</title><h1>Start</h1>" + PAINTED % "navigator.sendBeacon('/painted')"


def long_page(number):
    rows = "".join(f"<section class=c{n % 9}><h2>Part {n}</h2><p>{WORDS * 3}<a href=/start>a link</a></p><button>{n}</button></section>" for n in range(300))
    style = "".join(f".c{n} h2{{color:hsl({n * 40} 60% 40%)}}.c{n} p{{padding:{n}px}}" for n in range(9))
    work = "const seen={};for(let i=0;i<60000;i++){const k='k'+(i%977);seen[k]=(seen[k]||0)+i}document.title=document.title+Object.keys(seen).length%7;"
    frames = "".join(f"<iframe src=/frame?{number}.{n} width=90 height=40></iframe>" for n in range(6))
    after = f"location.href='/page?{number + 1}'" if number < PAGES else "navigator.sendBeacon('/finished')"
    return f"<!doctype html><title>Page {number}</title><style>{style}</style><h1>Page {number}</h1>{frames}{rows}<script>{work}</script>" + PAINTED % after


class Site(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    seen = []

    def answer(self, body=b"", code=200):
        self.send_response(code)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        name, _, number = self.path.partition("?")
        Site.seen.append((time.monotonic(), self.path))
        if name == "/start":
            return self.answer(start_page().encode())
        if name == "/page":
            return self.answer(long_page(int(number or 1)).encode())
        if name == "/frame":
            return self.answer(b"<!doctype html><p>A frame</p>")
        self.answer(code=404)

    def do_POST(self):
        Site.seen.append((time.monotonic(), self.path))
        self.rfile.read(int(self.headers.get("Content-Length") or 0))
        self.answer(code=204)

    def log_message(self, *_):
        pass


def wait_for(path, seconds):
    """When a request for `path` arrived, or nothing."""
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        for moment, name in list(Site.seen):
            if name == path:
                return moment
        time.sleep(0.01)
    return None


# ---- Processes

class Mac:
    def __init__(self):
        self.library = ctypes.CDLL(None)
        self.owner = self.library.responsibility_get_pid_responsible_for_pid

    def processes(self):
        pids = (ctypes.c_int * 16_384)()
        count = self.library.proc_listallpids(pids, ctypes.sizeof(pids))
        return [pid for pid in pids[:count] if pid > 0]

    def path(self, pid):
        text = ctypes.create_string_buffer(4_096)
        return text.value.decode(errors="replace") if self.library.proc_pidpath(pid, text, 4_096) > 0 else ""

    def memory(self, pid):
        usage = ctypes.create_string_buffer(512)
        if self.library.proc_pid_rusage(pid, 4, usage) != 0:
            return None
        return int.from_bytes(usage.raw[72:80], "little")

    def family(self, main):
        """Every process of an app: its path and its memory."""
        found = []
        for pid in self.processes():
            if pid == main or self.owner(pid) == main:
                size = self.memory(pid)
                if size is not None:
                    found.append({"pid": pid, "name": self.path(pid).rsplit("/", 1)[-1], "megabytes": round(size / MEGABYTE, 1)})
        return sorted(found, key=lambda item: -item["megabytes"])


def newest(executable, containing=""):
    """The process that runs this program, the newest one if there are several."""
    lines = subprocess.run(["ps", "-axo", "pid=,command="], capture_output=True, text=True).stdout.splitlines()
    found = [int(line.split(None, 1)[0]) for line in lines if line.split(None, 1)[1].startswith(executable) and containing in line]
    found = [pid for pid in found if "Helper" not in MAC.path(pid)]
    return max(found) if found else None


# ---- Browsers

class Browser:
    def __init__(self, name, app, identifier, home=None, flags=None):
        self.name, self.app, self.identifier, self.home, self.flags = name, app, identifier, home, flags
        self.program = subprocess.run(["defaults", "read", app + "/Contents/Info", "CFBundleExecutable"], capture_output=True, text=True).stdout.strip()
        self.executable = f"{app}/Contents/MacOS/{self.program}"
        self.version = subprocess.run(["defaults", "read", app + "/Contents/Info", "CFBundleShortVersionString"], capture_output=True, text=True).stdout.strip()

    def pid(self):
        return newest(self.executable, self.flags[0] if self.flags else "")

    def open(self, url):
        if self.flags:
            return subprocess.Popen([self.executable, *self.flags, url], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) if self.pid() else subprocess.run(["open", "-n", "-a", self.app, "--args", *self.flags, url])
        if self.home and not self.pid():
            return subprocess.run(["open", "-n", "-a", self.app, "--env", f"CFFIXED_USER_HOME={self.home}", url])
        subprocess.run(["open", "-a", self.app, url])

    def quit(self):
        pid = self.pid()
        if pid is None:
            return
        # Chrome runs beside the person's own, which a polite request by name could reach instead.
        if not self.flags:
            try:
                subprocess.run(["osascript", "-e", f'tell application id "{self.identifier}" to quit'], capture_output=True, timeout=20)
            except subprocess.TimeoutExpired:
                pass
        else:
            os.kill(pid, 15)
        for _ in range(100):
            if self.pid() != pid:
                break
            time.sleep(0.1)
        else:
            os.kill(pid, 15)
        time.sleep(1.5)


def measure(browser, keep_details=False):
    print(f"  {browser.name} {browser.version}: opening...", flush=True)
    result = {"name": browser.name, "version": browser.version}
    browser.quit()

    if browser.home:
        # The first time, Pontil downloads and prepares its block lists. That isn't what a normal day looks like.
        filters = pathlib.Path(browser.home) / "Library/Application Support/Pontil/Filters"
        if not list(filters.glob("Sites-*.sqlite")):
            (pathlib.Path(browser.home) / "Library").mkdir(parents=True, exist_ok=True)
            browser.open(f"http://localhost:{PORT}/start")
            for _ in range(120):
                if list(filters.glob("Sites-*.sqlite")):
                    break
                time.sleep(1)
            time.sleep(8)
            browser.quit()
    elif browser.flags:
        browser.open(f"http://localhost:{PORT}/start")
        time.sleep(8)
        browser.quit()

    times = []
    for _ in range(3):
        Site.seen.clear()
        began = time.monotonic()
        browser.open(f"http://localhost:{PORT}/start")
        drawn = wait_for("/painted", 30)
        if drawn:
            times.append(round((drawn - began) * 1000))
        time.sleep(1.5)
        browser.quit()
    result["opens"] = times

    print("    going through pages...", flush=True)
    Site.seen.clear()
    browser.open(f"http://localhost:{PORT}/page?1")
    wait_for("/finished", 120)
    moments = [moment for moment, name in Site.seen if name.startswith("/page?")]
    steps = [(b - a) * 1000 for a, b in zip(moments[5:], moments[6:])]
    result["pages"] = [round(step, 1) for step in steps]
    time.sleep(1)
    browser.quit()

    print("    holding five sites open...", flush=True)
    for site in SITES:
        browser.open(site)
        time.sleep(6)
    time.sleep(30)
    pid = browser.pid()
    result["processes"] = MAC.family(pid) if pid else []
    if keep_details and pid:
        for tool in (["vmmap", "-summary", str(pid)], ["heap", "-s", str(pid)], ["footprint", str(pid)]):
            try:
                out = subprocess.run(tool, capture_output=True, text=True, timeout=90)
                (HERE / f"{browser.name}-{browser.version}-{tool[0]}.txt").write_text(out.stdout + out.stderr)
            except Exception as problem:
                print(f"    {tool[0]}: {problem}")
    browser.quit()
    return result


def row(result):
    middle = lambda values: statistics.median(values) if values else None
    total = sum(item["megabytes"] for item in result["processes"])
    opens, page = middle(result["opens"]), middle(result["pages"])
    return f"{result['label']:<22}{f'{opens:.0f} ms' if opens else '-':>10}{f'{page:.0f} ms' if page else '-':>12}{f'{total:.0f} MB' if total else '-':>12}{len(result['processes']):>12}"


def main():
    label = sys.argv[1]
    HERE.mkdir(parents=True, exist_ok=True)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Site)
    threading.Thread(target=server.serve_forever, daemon=True).start()

    pontil = Browser("Pontil", "/Applications/Pontil.app", "app.pontil.Pontil", home=str(TEMP / "home"))
    everyday = pontil.pid()
    if everyday:
        # How it looks in real use, with the person's own extensions. Only names of processes, never of pages.
        (HERE / f"{label}-everyday.json").write_text(json.dumps(MAC.family(everyday), indent=1))
    browsers = [(label, pontil)]
    if label == "before":
        shutil.rmtree(TEMP, ignore_errors=True)
        if pathlib.Path("/Applications/Google Chrome.app").exists():
            browsers.append(("Chrome", Browser("Chrome", "/Applications/Google Chrome.app", "com.google.Chrome", flags=[f"--user-data-dir={TEMP}/chrome", "--no-first-run", "--no-default-browser-check"])))
        safari = Browser("Safari", "/Applications/Safari.app", "com.apple.Safari")
        if safari.pid():
            print("  Safari is open, so it is left alone.")
        else:
            browsers.append(("Safari", safari))
    for name, browser in browsers:
        try:
            result = measure(browser, keep_details=browser is pontil)
        except Exception as problem:
            print(f"    {browser.name} could not be measured: {problem}")
            continue
        result["label"] = f"Pontil {name}" if browser is pontil else name
        (HERE / f"{name}.json").write_text(json.dumps(result, indent=1))


def table():
    lines = [f"{'':<22}{'Opens in':>10}{'Each page':>12}{'Five sites':>12}{'Processes':>12}"]
    for name in ("before", "after", "Safari", "Chrome"):
        file = HERE / f"{name}.json"
        if file.exists():
            lines.append(row(json.loads(file.read_text())))
    text = "\n".join(lines)
    (HERE / "table.txt").write_text(text + "\n")
    print("\n" + text + "\n")


if __name__ == "__main__":
    if sys.argv[1] == "table":
        table()
    else:
        MAC = Mac()
        main()
