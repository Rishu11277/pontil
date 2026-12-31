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

  // On the Chrome Web Store, the store's own button adds the extension to Pontil.
  if (isTop && location.hostname === "chromewebstore.google.com") {
    const words = { add: "Add to Pontil", adding: "Adding…", added: "In Pontil" };
    let known = "", state = "add", since = 0, told = "";
    const current = () => location.pathname.match(/\/detail\/(?:[^/]+\/)?([a-p]{32})(?:\/|$)/)?.[1] ?? "";
    const label = (button) => {
      const walker = document.createTreeWalker(button, NodeFilter.SHOW_TEXT);
      for (let node = walker.nextNode(); node; node = walker.nextNode()) if (node.data.trim()) return node;
      return null;
    };
    // Banners that suggest installing Chrome have buttons too. The one that adds the extension says so, or is switched off here.
    const find = () => {
      const all = [...document.querySelectorAll("button, [role=button]")];
      const chosen = all.find((button) => button.dataset.pontil === known);
      if (chosen) return chosen;
      const named = all.filter((button) => /\bChrome\b/.test(button.textContent) && button.textContent.trim().length < 48);
      return named.find((button) => /^\W*add to chrome/i.test(button.textContent.trim())) ?? named.find((button) => button.disabled);
    };
    const update = () => {
      const id = current();
      if (id !== known) { known = id; state = "add"; since = Date.now(); told = ""; for (const old of document.querySelectorAll("[data-pontil]")) delete old.dataset.pontil; }
      if (!id) return;
      const button = find(), text = button && label(button);
      if (text) {
        button.dataset.pontil = id;
        if (text.data !== words[state]) text.data = words[state];
        const isBusy = state === "adding";
        if (button.disabled !== isBusy) button.disabled = isBusy;
        button.removeAttribute("aria-disabled");
        if (told !== "button") { told = "button"; post({ type: "store", event: "button", id }); }
      } else if (!told && Date.now() - since > 4000) {
        told = "no-button";
        post({ type: "store", event: "no-button", id });
      }
    };
    globalThis.pontil = Object.assign(globalThis.pontil ?? {}, { showStore: (next, id) => { if (id === current()) { state = next; update(); } } });
    // Before the store's own code, which would only suggest installing Chrome.
    for (const name of ["click", "mousedown", "mouseup", "pointerdown", "pointerup"]) {
      window.addEventListener(name, (event) => {
        const button = event.target instanceof Element && event.target.closest("[data-pontil]");
        if (!button || !current()) return;
        event.stopImmediatePropagation();
        event.preventDefault();
        if (name === "click" && event.isTrusted && state !== "adding") post({ type: "store", event: "click", id: current() });
      }, { capture: true });
    }
    setInterval(update, 400);
  }

  // Sign-in forms.
  const isPassword = (node) => node instanceof HTMLInputElement && node.type === "password" && !node.disabled && !node.readOnly;
  const visible = (node) => node.getClientRects().length > 0 && getComputedStyle(node).visibility !== "hidden";
  const passwords = (root) => [...root.querySelectorAll("input[type=password]")].filter((node) => isPassword(node) && visible(node));
  const usernameFor = (password) => {
    const root = password?.form ?? document;
    const fields = [...root.querySelectorAll("input")].filter((node) =>
      ["text", "email", "tel", "url", ""].includes(node.getAttribute("type")?.toLowerCase() ?? "") && visible(node) && !node.disabled);
    if (!password) return fields.find((node) => /\b(username|email)\b/.test(node.autocomplete)) ?? null;
    const before = fields.filter((node) => password.compareDocumentPosition(node) & Node.DOCUMENT_POSITION_PRECEDING);
    return before.find((node) => /\b(username|email)\b/.test(node.autocomplete)) ?? before.at(-1) ?? null;
  };
  const isNew = (field) => field.autocomplete === "new-password" || passwords(field.form ?? document).length > 1;

  document.addEventListener("focusin", (event) => {
    if (!event.isTrusted) return;
    const field = event.composedPath()[0];
    if (isPassword(field)) post({ type: "login-focus", isNew: isNew(field) });
    else if (field instanceof HTMLInputElement && (field === usernameFor(passwords(document)[0]))) post({ type: "login-focus", isNew: false });
  }, true);
  document.addEventListener("focusout", (event) => {
    if (event.isTrusted && event.target instanceof HTMLInputElement) post({ type: "login-blur" });
  }, true);

  // Whether leaving now could lose something the person wrote.
  let hasTyped = false;
  document.addEventListener("input", (event) => {
    const node = event.composedPath()[0];
    if (event.isTrusted && !["password", "search", "checkbox", "radio", "range"].includes(node?.type)) hasTyped = true;
  }, { passive: true, capture: true });
  document.addEventListener("submit", () => { hasTyped = false; }, true);

  let lastUsername = "";
  const capture = () => {
    const field = passwords(document).findLast((node) => node.value);
    const name = usernameFor(field)?.value ?? "";
    if (!field) { if (name) lastUsername = name; return; }
    post({ type: "login-submit", username: name || lastUsername, password: field.value });
  };
  document.addEventListener("submit", (event) => { if (event.isTrusted) capture(); }, true);
  document.addEventListener("keydown", (event) => {
    if (event.isTrusted && event.key === "Enter" && event.target instanceof HTMLInputElement) capture();
  }, true);
  document.addEventListener("click", (event) => {
    if (event.isTrusted && event.composedPath().some((node) => node instanceof HTMLButtonElement || (node instanceof HTMLInputElement && ["submit", "button", "image"].includes(node.type)) || node.getAttribute?.("role") === "button")) capture();
  }, true);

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

  const setValue = (field, value) => {
    field.focus();
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set.call(field, value);
    for (const name of ["input", "change"]) field.dispatchEvent(new Event(name, { bubbles: true }));
  };

  globalThis.pontil = {
    ...globalThis.pontil,
    fill(username, password) {
      const field = passwords(document)[0];
      const user = usernameFor(field);
      if (user && username) setValue(user, username);
      if (field) for (const node of isNew(field) ? passwords(field.form ?? document) : [field]) setValue(node, password);
      return Boolean(user || field);
    },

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
    const paragraphs = [...document.querySelectorAll("article p, main p, [role=main] p, p")].slice(0, 200)
      .reduce((total, node) => total + (node.textContent.length > 80 ? node.textContent.length : 0), 0);
    post({ type: "page", icons, isReadable: paragraphs > 900 && location.pathname.length > 1 });
  };
  if (document.readyState === "complete") describe();
  else addEventListener("load", () => setTimeout(describe, 60), { once: true });
  document.addEventListener("DOMContentLoaded", describe, { once: true });
})();
