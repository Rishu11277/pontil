// Runs in Pontil's own JavaScript world. Pages cannot see or call anything here.
(() => {
  "use strict";
  const post = (message) => webkit.messageHandlers.pontil.postMessage(message);
  const isTop = window === window.top;

  // Link addresses for the status label and the context menu.
  let hovered = "";
  const report = (link) => {
    if (link === hovered) return;
    hovered = link;
    post({ type: "hover", url: link });
  };
  const linkFor = (event) => {
    const node = event.composedPath().find((item) => item instanceof HTMLAnchorElement || item instanceof SVGAElement);
    if (!node) return "";
    return typeof node.href === "string" ? node.href : new URL(node.href.baseVal, document.baseURI).href;
  };
  document.addEventListener("mouseover", (event) => { try { report(linkFor(event)); } catch { report(""); } }, { passive: true, capture: true });
  document.addEventListener("mouseleave", () => report(""), { passive: true });

  // In the extension stores, the store's own button adds the extension to Pontil.
  const hide = (node) => node?.style.setProperty("display", "none", "important");
  const store = isTop && {
    "chromewebstore.google.com": {
      name: () => location.pathname.match(/\/detail\/(?:[^/]+\/)?([a-p]{32})(?:\/|$)/)?.[1] ?? "",
      find: () => {
        const named = [...document.querySelectorAll("button, [role=button]")].filter((node) => /\bChrome\b/.test(node.textContent) && node.textContent.trim().length < 48);
        return named.find((node) => /^\W*add to chrome/i.test(node.textContent.trim())) ?? named.find((node) => node.disabled);
      },
      tidy: () => {
        // The strip above everything else that suggests installing Chrome.
        const heading = document.querySelector("h1");
        let strip = [...document.querySelectorAll("a, button")].find((node) => /\bChrome\b/.test(node.textContent) && node.offsetHeight > 0 && !node.dataset.pontil
          && !/add to/i.test(node.textContent) && !node.closest("footer") && (!heading || heading.compareDocumentPosition(node) & Node.DOCUMENT_POSITION_PRECEDING));
        while (strip?.parentElement && strip.parentElement !== document.body && strip.parentElement.offsetHeight < 110) strip = strip.parentElement;
        if (strip && strip.offsetHeight < 110) hide(strip);
      },
    },
    "addons.mozilla.org": {
      name: () => { const name = location.pathname.match(/\/addon\/([^/]+)/)?.[1] ?? ""; try { return decodeURIComponent(name); } catch { return name; } },
      find: () => document.querySelector(".GetFirefoxButton-button, .AMInstallButton-button"),
      tidy: () => { for (const node of document.querySelectorAll(".QRCard, .InstallButtonWrapper-download, .GetFirefoxButton-callout")) hide(node); },
    },
  }[location.hostname];
  if (store) {
    const words = { add: "Add to Pontil", adding: "Adding…", added: "In Pontil" };
    let known = "", state = "add", since = 0, told = "";
    const label = (button) => {
      const walker = document.createTreeWalker(button, NodeFilter.SHOW_TEXT);
      for (let node = walker.nextNode(); node; node = walker.nextNode()) if (node.data.trim()) return node;
      return null;
    };
    const update = () => {
      const id = store.name();
      if (id !== known) {
        known = id; state = "add"; since = Date.now(); told = "";
        for (const old of document.querySelectorAll("[data-pontil]")) delete old.dataset.pontil;
      }
      store.tidy();
      if (!id) return;
      const button = document.querySelector("[data-pontil]") ?? store.find(), text = button && label(button);
      if (text) {
        button.dataset.pontil = id;
        if (text.data !== words[state]) text.data = words[state];
        if ("disabled" in button && button.disabled !== (state === "adding")) button.disabled = state === "adding";
        button.style.opacity = state === "adding" ? "0.6" : "";
        button.removeAttribute("aria-disabled");
        if (told !== "button") { told = "button"; post({ type: "store", event: "button", id }); }
      } else if (!told && Date.now() - since > 4000) {
        told = "no-button";
        post({ type: "store", event: "no-button", id });
      }
    };
    globalThis.pontil = Object.assign(globalThis.pontil ?? {}, { showStore: (next, id) => { if (id === store.name()) { state = next; update(); } } });
    // Before the store's own code, which would only suggest another browser.
    for (const name of ["click", "mousedown", "mouseup", "pointerdown", "pointerup"]) {
      window.addEventListener(name, (event) => {
        const button = event.target instanceof Element && event.target.closest("[data-pontil]");
        if (!button || !store.name()) return;
        event.stopImmediatePropagation();
        event.preventDefault();
        if (name === "click" && event.isTrusted && state !== "adding") post({ type: "store", event: "click", id: store.name() });
      }, { capture: true });
    }
    let waiting = 0;
    const soon = () => { waiting ||= setTimeout(() => { waiting = 0; update(); }, 60); };
    new MutationObserver(soon).observe(document, { childList: true, subtree: true });
    setInterval(update, 1500);
  }

  // Whether leaving now could lose something the person wrote.
  let hasTyped = false;
  document.addEventListener("input", (event) => {
    const node = event.composedPath()[0];
    if (event.isTrusted && !["password", "search", "checkbox", "radio", "range"].includes(node?.type)) hasTyped = true;
  }, { passive: true, capture: true });
  document.addEventListener("submit", () => { hasTyped = false; }, true);

  // Many sites wait for one of these files, or complain when it is missing. If it was blocked, Pontil answers in its place.
  const commonFiles = [
    [/^https?:\/\/((www|ssl)\.)?google-analytics\.com\/(analytics|ga)\.js/, "google-analytics"],
    [/^https?:\/\/www\.googletagmanager\.com\/(gtm|gtag\/js)/, "gtm.js"],
    [/^https?:\/\/pagead2\.googlesyndication\.com\/pagead\/js\/adsbygoogle\.js/, "adsbygoogle"],
    [/^https?:\/\/(www\.googletagservices|securepubads\.g\.doubleclick|pagead2\.googlesyndication)\.(com|net)\/tag\/js\/gpt\.js/, "gpt"],
    [/^https?:\/\/c\.amazon-adsystem\.com\/aax2\/(apstag|amzn_ads)\.js/, "apstag"],
    [/^https?:\/\/(sb?|b)\.scorecardresearch\.com\/(beacon|cs)/, "beacon"],
    [/^https?:\/\/widgets\.outbrain\.com\/outbrain\.js/, "outbrain"],
    [/^https?:\/\/imasdk\.googleapis\.com\/js\/sdkloader\/ima3(_debug)?\.js/, "google-ima"],
  ];
  const unanswered = new Map();
  addEventListener("error", (event) => {
    const node = event.target;
    if (!(node instanceof HTMLScriptElement) || !node.src) return;
    const name = commonFiles.find(([address]) => address.test(node.src))?.[1];
    if (!name) return;
    event.stopImmediatePropagation();
    const id = `${name}-${unanswered.size}`;
    unanswered.set(id, node);
    post({ type: "blocked-file", name, id });
  }, true);

  globalThis.pontil = {
    ...globalThis.pontil,
    fileAnswered(id) { unanswered.get(id)?.dispatchEvent(new Event("load")); },

    article() {
      const copy = document.cloneNode(true);
      const result = new Readability(copy, { charThreshold: 300 }).parse();
      if (!result?.content) return null;
      if (result.byline) {
        // Pontil shows the author above the article, so the same line inside it goes.
        const body = new DOMParser().parseFromString(result.content, "text/html").body, author = result.byline.toLowerCase();
        const line = [...body.querySelectorAll("p, address, div")].slice(0, 6).find((node) => node.children.length < 4 && node.textContent.length < 160 && /^(by\b|\S)/i.test(node.textContent.trim()) && node.textContent.toLowerCase().includes(author) && !/[.!?]\s*$/.test(node.textContent.trim()));
        if (line) { line.remove(); result.content = body.innerHTML; }
      }
      return {
        title: result.title ?? document.title, byline: result.byline ?? "", site: result.siteName ?? "",
        content: result.content, language: result.lang ?? document.documentElement.lang ?? "", direction: result.dir ?? "",
        words: (result.textContent ?? "").trim().split(/\s+/).length,
      };
    },

    text(limit) {
      const root = document.querySelector("article, main, [role=main]") ?? document.body;
      const text = (root?.innerText ?? "").trim();
      return (text.length > 400 ? text : document.body?.innerText ?? "").slice(0, limit);
    },

    hasTyped() { return hasTyped; },

    /// Pictures further down only load when someone gets there. This waits for them, but not for long.
    async loadPictures() {
      const pictures = [...document.images].filter((image) => !image.complete || image.loading === "lazy");
      for (const image of pictures) image.loading = "eager";
      const loaded = pictures.map((image) => image.complete ? null : new Promise((done) => { image.addEventListener("load", done, { once: true }); image.addEventListener("error", done, { once: true }); }));
      await Promise.race([Promise.all(loaded), new Promise((done) => setTimeout(done, 4000))]);
    },

    /** Which match of some words is selected, and how many there are. Nothing when the page is too big to count quickly. */
    matches(words) {
      const wanted = words.toLowerCase().replace(/\s+/g, " "), started = performance.now(), chosen = getSelection()?.rangeCount ? getSelection().getRangeAt(0) : null;
      if (!wanted || !document.body) return null;
      const flat = (text) => text.toLowerCase().replace(/\s+/g, " "), blocks = new Map();
      // Words never run from one paragraph into the next.
      const block = (node) => {
        if (!node || node === document.body) return node;
        if (!blocks.has(node)) blocks.set(node, /^(inline|contents)$/.test(getComputedStyle(node).display) ? block(node.parentElement) : node);
        return blocks.get(node);
      };
      const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT), shown = new Map();
      let text = "", last = null, place = -1;
      for (let node = walker.nextNode(); node; node = walker.nextNode()) {
        const parent = node.parentElement;
        if (!parent || !node.data) continue;
        if (!shown.has(parent)) shown.set(parent, !/^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE|TEXTAREA)$/.test(parent.tagName) && parent.checkVisibility({ visibilityProperty: true }));
        if (!shown.get(parent)) continue;
        if (performance.now() - started > 120) return null;
        const around = block(parent);
        if (around !== last) { text += "\n"; last = around; }
        if (chosen?.startContainer === node) place = text.length + flat(node.data.slice(0, chosen.startOffset)).length;
        text += flat(node.data);
      }
      let total = 0, index = 0;
      for (let at = text.indexOf(wanted); at >= 0; at = text.indexOf(wanted, at + wanted.length)) {
        total += 1;
        if (place >= 0 && at <= place) index = total;
      }
      return [index, total];
    },
    selection() { return String(getSelection() ?? "").trim().slice(0, 500); },

    async pictureInPicture() {
      if (document.pictureInPictureElement) { await document.exitPictureInPicture(); return true; }
      const video = [...document.querySelectorAll("video")]
        .filter((node) => node.readyState > 0)
        .sort((a, b) => (Number(!b.paused) - Number(!a.paused)) || b.clientWidth * b.clientHeight - a.clientWidth * a.clientHeight)[0];
      if (!video) return false;
      video.disablePictureInPicture = false;
      if (video.webkitSupportsPresentationMode?.("picture-in-picture")) {
        video.webkitSetPresentationMode(video.webkitPresentationMode === "picture-in-picture" ? "inline" : "picture-in-picture");
        return true;
      }
      await video.requestPictureInPicture();
      return true;
    },
  };

  // The block lists know thousands of class names and ids that belong to ads. Pontil looks up the ones this page uses,
  // which is far quicker than trying every rule on every page.
  if (/^https?:$/.test(location.protocol)) {
    const seen = new Set(), texts = new Set();
    let found = [], added = [], timer = 0;
    const note = (name) => { if (!seen.has(name)) { seen.add(name); found.push(name); } };
    const look = (node) => {
      const id = node.getAttribute("id"), text = node.getAttribute("class");
      if (id) note("#" + id);
      if (text && !texts.has(text)) {
        texts.add(text);
        for (const name of text.split(/\s+/)) if (name) note("." + name);
      }
    };
    const lookInside = (root) => { look(root); for (const node of root.querySelectorAll("[class],[id]")) look(node); };
    const tell = (isFirst) => {
      // An empty frame has nothing to hide. One with links or styles can need the rules that no name leads to.
      if (!found.length && !(isFirst && !isTop && document.querySelector("a[href],iframe,[style]"))) return;
      for (let start = 0; start === 0 || start < found.length; start += 20000) post({ type: "names", names: found.slice(start, start + 20000) });
      found = [];
    };
    const survey = () => {
      timer = 0;
      const nodes = added, batch = new Set(added);
      added = [];
      // What sits inside another new element is found there.
      for (const node of nodes) if (node.isConnected && !batch.has(node.parentNode)) lookInside(node);
      tell(false);
    };
    const begin = () => {
      if (document.documentElement) lookInside(document.documentElement);
      tell(true);
      new MutationObserver((changes) => {
        for (const change of changes) for (const node of change.addedNodes) if (node.nodeType === 1) added.push(node);
        if (added.length && !timer) timer = setTimeout(survey, 40);
      }).observe(document, { childList: true, subtree: true });
    };
    if (document.readyState === "loading") {
      // A long page shows its beginning before all of it has arrived.
      const early = isTop && setInterval(() => { if (document.body) { lookInside(document.documentElement); tell(false); } }, 120);
      document.addEventListener("DOMContentLoaded", () => { clearInterval(early); begin(); }, { once: true });
    } else {
      begin();
    }
  }

  if (!isTop) return;

  // The best icon the page offers, and whether it looks like something to read.
  const describe = () => {
    const icons = [...document.querySelectorAll("link[rel~=icon], link[rel=apple-touch-icon], link[rel=apple-touch-icon-precomposed]")]
      .map((node) => {
        const size = Math.max(0, ...(node.getAttribute("sizes") ?? "").split(/\s+/).map((text) => parseInt(text) || 0));
        const vector = node.type === "image/svg+xml" || /\.svg(\?|$)/.test(node.href);
        const touch = node.rel.startsWith("apple");
        // Something near 64 px stays sharp at every size Pontil draws.
        const score = vector ? 60 : size ? 100 - Math.abs(Math.min(size, 256) - 64) / 4 : touch ? 70 : 30;
        return { url: node.href, score: node.media && !matchMedia(node.media).matches ? -1 : score };
      })
      .filter((icon) => /^(https?|data):/.test(icon.url)).sort((a, b) => b.score - a.score).map((icon) => icon.url).slice(0, 4);
    const texts = [...document.querySelectorAll("article p, main p, [role=main] p, p")].slice(0, 200).map((node) => node.textContent);
    const paragraphs = texts.reduce((total, text) => total + (text.length > 80 ? text.length : 0), 0);
    // A few words are enough to tell which language a page is in.
    let sample = texts.filter((text) => text.length > 40).slice(0, 6).join(" ").slice(0, 600);
    if (sample.length < 120) sample = [sample, ...[...document.querySelectorAll("h1, h2, h3, li, a")].slice(0, 60).map((node) => node.textContent)].join(" ").slice(0, 600);
    post({ type: "page", icons, isReadable: paragraphs > 900 && location.pathname.length > 1, language: document.documentElement.lang, sample: sample.replace(/\s+/g, " ").trim() });
  };
  if (document.readyState === "complete") describe();
  else addEventListener("load", () => setTimeout(describe, 60), { once: true });
  document.addEventListener("DOMContentLoaded", describe, { once: true });
})();
