"""Visits the comparison pages in Firefox, with and without uBlock Origin, and prints what each page says."""
import json, pathlib, sys, time
from selenium import webdriver
from selenium.webdriver.firefox.options import Options

folder = pathlib.Path(__file__).parent
def run(addon):
    options = Options(); options.add_argument("--headless"); options.page_load_strategy = "eager"
    options.set_preference("media.autoplay.default", 0)
    driver = webdriver.Firefox(options=options); driver.set_window_size(1360, 900); driver.set_page_load_timeout(45); driver.set_script_timeout(20)
    name = "ublock" if addon else "none"
    if addon:
        driver.install_addon(addon, temporary=True)
        time.sleep(75)  # The add-on downloads and compiles its lists first.
    for page in json.loads((folder / "pages.json").read_text()):
        try:
            driver.get(page["url"]); time.sleep(page["wait"]); result = driver.execute_async_script("const done = arguments[0]; (async () => {" + page["read"] + "})().then(done, (error) => done(String(error)))")
        except Exception as error: result = "failed: " + str(error).split("\n")[0][:120]
        print("COMPARE", name, "|", page["name"], "|", result, flush=True)
    look = (folder / "look.js").read_text()
    for url in (folder / "sites.txt").read_text().split():
        try:
            driver.get(url); time.sleep(6)
            driver.execute_script("scrollTo(0, 1500)"); time.sleep(3); driver.execute_script("scrollTo(0, 3000)"); time.sleep(3)
            result = driver.execute_script(look)
        except Exception as error: result = "failed: " + str(error).split("\n")[0][:120]
        print("COMPARE", name, "|", url, "|", result, flush=True)
    driver.quit()
run(sys.argv[1] if len(sys.argv) > 1 else None)
