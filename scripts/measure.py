"""Measures how fast browsers open and how much memory they use. Run scripts/measure.sh instead of this.

Every browser does the same: it opens a small local page five times from a standstill, goes through sixty local pages,
and then holds five real sites open. Pontil and Chrome use an empty profile in /tmp, so nobody's own tabs are touched.
Safari has no such profile, so its test pages get windows of their own, which are closed again. Every run starts without
the tabs of the one before.
Memory is what Activity Monitor shows, for the app and every process that macOS runs for it."""
import ctypes
import http.server
import json
import os
import pathlib
import re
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
PAGES = 80
OPENINGS = 5
MEGABYTE = 1_048_576

# ---- The local pages

PAINTED = "<script>addEventListener('load',()=>{let sent=0;const go=()=>{if(!sent++)navigator.sendBeacon('/painted')};requestAnimationFrame(()=>requestAnimationFrame(go));setTimeout(go,1500)})</script>"
# Waiting for the screen would round every page up to its next refresh, so these go on as soon as they have loaded.
LOADED = "<script>addEventListener('load',()=>setTimeout(()=>{%s},0))</script>"
WORDS = "Glass flows when it is hot and keeps its shape when it is cold. "


def start_page():
    return "<!doctype html><title>Start</title><h1>Start</h1>" + PAINTED


def long_page(number):
    rows = "".join(f"<section class=c{n % 9}><h2>Part {n}</h2><p>{WORDS * 3}<a href=/start>a link</a></p><button>{n}</button></section>" for n in range(300))
    style = "".join(f".c{n} h2{{color:hsl({n * 40} 60% 40%)}}.c{n} p{{padding:{n}px}}" for n in range(9))
    work = "const seen={};for(let i=0;i<60000;i++){const k='k'+(i%977);seen[k]=(seen[k]||0)+i}document.title=document.title+Object.keys(seen).length%7;"
    frames = "".join(f"<iframe src=/frame?{number}.{n} width=90 height=40></iframe>" for n in range(6))
    after = f"location.href='/page?{number + 1}'" if number < PAGES else "navigator.sendBeacon('/finished')"
    return f"<!doctype html><title>Page {number}</title><style>{style}</style><h1>Page {number}</h1>{frames}{rows}<script>{work}</script>" + LOADED % after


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
    """The process that runs this program, the newest one if there are several. macOS keeps the real Safari elsewhere."""
    lines = subprocess.run(["ps", "-axo", "pid=,command="], capture_output=True, text=True).stdout.splitlines()
    found = [int(line.split(None, 1)[0]) for line in lines if line.split(None, 1)[1].startswith((executable, "/System/Volumes/Preboot/Cryptexes/App/System" + executable)) and containing in line]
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

    def forget_tabs(self):
        """Each run starts with no tabs from the one before."""
        if self.home:
            (pathlib.Path(self.home) / "Library/Application Support/Pontil/Session.json").unlink(missing_ok=True)

    def script(self, *lines):
        command = [part for line in lines for part in ("-e", line)]
        try:
            return subprocess.run(["osascript", *command], capture_output=True, text=True, timeout=60).stdout.strip()
        except subprocess.TimeoutExpired:
            return ""

    def open_sites(self):
        """Returns the window that Safari uses for them, so that only this one is closed again."""
        window = ""
        for site in SITES:
            if self.name != "Safari":
                self.open(site)
            elif not window:
                self.script('tell application "Safari"', "activate", f'make new document with properties {{URL:"{site}"}}', "end tell")
                window = self.script('tell application "Safari" to get id of front window')
                if not window:
                    raise RuntimeError("macOS doesn't let Terminal control Safari")
            else:
                self.script(f'tell application "Safari" to tell window id {window}', f'set current tab to (make new tab with properties {{URL:"{site}"}})', "end tell")
            time.sleep(5)
        return window

    def close_tests(self, window=""):
        if self.name != "Safari" or not self.pid():
            return
        if window:
            # macOS may have put the test pages into a window that was already there.
            own = len(SITES)
            self.script('tell application "Safari"', f"if (count of tabs of window id {window}) > {own} then", f"close (tabs -{own} thru -1 of window id {window})", "else", f"close window id {window}", "end if", "end tell")
        self.script('tell application "Safari"', "repeat with w in (every window)", "try", f'close (every tab of w whose URL starts with "http://localhost:{PORT}/")', "end try", "end repeat", "end tell")

    def open(self, url, *settings):
        if self.flags:
            return subprocess.Popen([self.executable, *self.flags, url], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) if self.pid() else subprocess.run(["open", "-n", "-a", self.app, "--args", *self.flags, url])
        if self.home and not self.pid():
            return subprocess.run(["open", "-n", "-a", self.app, "--env", f"CFFIXED_USER_HOME={self.home}", *(part for setting in settings for part in ("--env", setting)), url])
        subprocess.run(["open", "-a", self.app, url])

    def quit(self):
        pid = self.pid()
        if pid is None:
            return self.forget_tabs()
        self.close_tests()
        # Chrome runs beside the person's own, which a polite request by name could reach instead.
        if not self.flags:
            self.script(f'tell application id "{self.identifier}" to quit')
        else:
            os.kill(pid, 15)
        for _ in range(100):
            if self.pid() != pid:
                break
            time.sleep(0.1)
        else:
            # Only a browser with a test profile may be forced.
            if not self.home and not self.flags:
                raise SystemExit(f"{self.name} didn't quit, so nothing more was measured. Quit it yourself and start again.")
            os.kill(pid, 15)
        time.sleep(1.5)
        self.forget_tabs()


def are_lists_ready(home):
    """When the lists were last prepared, or nothing. Pontil writes this file last."""
    try:
        lists = json.loads((pathlib.Path(home) / "Library/Application Support/Pontil/Filters/Lists.json").read_text())
        return lists["updated"] if lists["documents"] and lists["filters"] else None
    except (OSError, ValueError, KeyError):
        return None


def openings(browser, label, *settings):
    """How long it takes until a page is on the screen. Pontil also says in this Mac's log how far it has come by when."""
    times, began_at, drawn_at = [], [], []
    for _ in range(OPENINGS):
        Site.seen.clear()
        began = time.monotonic()
        began_at.append(time.time())
        browser.open(f"http://localhost:{PORT}/start", *settings)
        drawn = wait_for("/painted", 30)
        if drawn:
            times.append(round((drawn - began) * 1000))
        drawn_at.append(round(((drawn or 0) - began) * 1000))
        time.sleep(1.5)
        browser.quit()
    if label:
        seconds = int(time.time() - began_at[0]) + 5
        shown = subprocess.run(["log", "show", "--last", f"{seconds}s", "--style", "compact", "--predicate", 'subsystem == "app.pontil.Pontil" AND category == "opening"'], capture_output=True, text=True)
        steps = {}
        for line in shown.stdout.splitlines():
            found = re.match(r"(\d+-\d+-\d+ \d+:\d+:\d+)\.(\d+) .*\[app\.pontil\.Pontil:opening\] (.+)$", line)
            if not found:
                continue
            moment = time.mktime(time.strptime(found[1], "%Y-%m-%d %H:%M:%S")) + float("0." + found[2])
            run = max((n for n, start in enumerate(began_at) if start <= moment), default=None)
            if run is not None:
                steps.setdefault(found[3], {})[run] = round((moment - began_at[run]) * 1000)
        text = "".join(f"{step:<22}" + "".join(f"{values.get(run, '-'):>7}" for run in range(OPENINGS)) + "\n" for step, values in steps.items())
        text += f"{'on the screen':<22}" + "".join(f"{value:>7}" for value in drawn_at) + "\n"
        (HERE / f"{label}-steps.txt").write_text(text if steps else shown.stdout[:2000] + shown.stderr[:2000] + text)
    return times


def measure(label, browser, keep_details=False):
    print(f"  {browser.name} {browser.version}: opening...", flush=True)
    result = {"name": browser.name, "version": browser.version}
    browser.quit()

    if browser.home:
        # The first time, Pontil downloads and prepares its block lists. That isn't what a normal day looks like.
        (pathlib.Path(browser.home) / "Library").mkdir(parents=True, exist_ok=True)
        print("    preparing the block lists...", flush=True)
        browser.open(f"http://localhost:{PORT}/start")
        time.sleep(14)
        for _ in range(150):
            if are_lists_ready(browser.home):
                break
            time.sleep(1)
        time.sleep(4)
        browser.quit()
        result["lists"] = are_lists_ready(browser.home)
    elif browser.flags:
        browser.open(f"http://localhost:{PORT}/start")
        time.sleep(8)
        browser.quit()

    result["opens"] = openings(browser, label if keep_details else None)
    if keep_details and label == "after":
        # The same without WebKit's processes getting ready early, to see whether that is worth it.
        result["opens without warming up"] = openings(browser, label + "-cold", "PONTIL_COLD=1")
        print(f"    opens in {statistics.median(result['opens'])} ms, without warming up in {statistics.median(result['opens without warming up'])} ms")
    if "opening" in sys.argv:
        result.update(pages=[], processes=[])
        return result

    print("    going through pages...", flush=True)
    Site.seen.clear()
    browser.open(f"http://localhost:{PORT}/page?1")
    watches = []
    if keep_details:
        # The first half is timed alone, because looking at a process slows it down. The rest shows where time goes.
        wait_for(f"/page?{PAGES // 2}", 60)
        family = [item for item in MAC.family(browser.pid() or 0) if item["name"] in ("Pontil", "com.apple.WebKit.WebContent", "com.apple.WebKit.Networking")]
        watches = [subprocess.Popen(["sample", str(item["pid"]), "2", "1", "-file", str(HERE / f"{label}-pages-{item['name'].split('.')[-1]}-{item['pid']}.txt")], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) for item in family]
    wait_for("/finished", 120)
    for watch in watches:
        watch.wait(60)
    moments = [moment for moment, name in Site.seen if name.startswith("/page?")][:PAGES // 2 if keep_details else PAGES]
    steps = [(b - a) * 1000 for a, b in zip(moments[5:], moments[6:])]
    result["pages"] = [round(step, 1) for step in steps]
    time.sleep(1)
    browser.quit()

    print("    holding five sites open...", flush=True)
    window = browser.open_sites()
    time.sleep(20)
    pid = browser.pid()
    result["processes"] = MAC.family(pid) if pid else []
    if keep_details and pid:
        for tool in (["vmmap", "-summary", str(pid)], ["heap", "-s", str(pid)], ["footprint", str(pid)]):
            try:
                out = subprocess.run(tool, capture_output=True, text=True, timeout=90)
                (HERE / f"{label}-{tool[0]}.txt").write_text(out.stdout + out.stderr)
            except Exception as problem:
                print(f"    {tool[0]}: {problem}")
    browser.close_tests(window)
    browser.quit()
    if keep_details:
        # What Pontil does while it opens.
        watch = subprocess.Popen(["sample", "Pontil", "2", "1", "-wait", "-file", str(HERE / f"{label}-opening.txt")], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(1)
        browser.open(f"http://localhost:{PORT}/start")
        try:
            watch.wait(30)
        except subprocess.TimeoutExpired:
            watch.kill()
        browser.quit()
    if browser.home and are_lists_ready(browser.home) != result["lists"]:
        print("    Careful: the block lists were prepared again during this.")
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

    installed = Browser("Pontil", "/Applications/Pontil.app", "app.pontil.Pontil")
    everyday = installed.pid()
    if everyday:
        # How it looks in real use, with the person's own extensions. Only names of processes, never of pages.
        (HERE / f"everyday-{label}.json").write_text(json.dumps(MAC.family(everyday), indent=1))
        installed.quit()
    app = sys.argv[2] if len(sys.argv) > 2 else "/Applications/Pontil.app"
    pontil = Browser("Pontil", app, "app.pontil.Pontil", home=str(TEMP / "home"))
    browsers = [(label, pontil)]
    if label == "before":
        if pathlib.Path("/Applications/Google Chrome.app").exists():
            browsers.append(("Chrome", Browser("Chrome", "/Applications/Google Chrome.app", "com.google.Chrome", flags=[f"--user-data-dir={TEMP}/chrome", "--no-first-run", "--no-default-browser-check"])))
        safari = Browser("Safari", "/Applications/Safari.app", "com.apple.Safari")
        if safari.pid():
            print("  Safari is open, so it is left alone and not measured.")
        else:
            browsers.append(("Safari", safari))
    for name, browser in browsers:
        try:
            result = measure(name, browser, keep_details=browser is pontil)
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
