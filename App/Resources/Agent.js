// Lets Pontil's assistant see and use a page. Runs in Pontil's own JavaScript world, so the page can't call it.
globalThis.pontilAgent ??= (() => {
  "use strict";
  let nodes = [];
  const clean = (text, limit = 70) => (text ?? "").replace(/\s+/g, " ").trim().slice(0, limit);
  const kinds = "a[href], button, input, textarea, select, summary, [contenteditable=''], [contenteditable=true], [role=button], [role=link], [role=tab], [role=menuitem], [role=checkbox], [role=radio], [role=switch], [role=option], [role=combobox], [role=searchbox], [role=textbox], [role=row], [role=treeitem], [role=listitem][tabindex]";

  const isShown = (node) => {
    const box = node.getBoundingClientRect();
    if (box.width < 4 || box.height < 4 || box.bottom < -40 || box.top > innerHeight + 240 || box.right < 0 || box.left > innerWidth) return false;
    const style = getComputedStyle(node);
    if (style.visibility === "hidden" || style.display === "none" || style.pointerEvents === "none") return false;
    // Something in front of it, such as a dialog, would take the click.
    const x = Math.min(Math.max(box.left + box.width / 2, 0), innerWidth - 1), y = box.top + box.height / 2;
    if (y < 0 || y >= innerHeight) return true;
    const top = document.elementFromPoint(x, y);
    return !top || top === node || node.contains(top) || top.contains(node) || Boolean(node.labels && [...node.labels].some((label) => label.contains(top)));
  };

  // A label can wrap its menu. Then its text includes every choice, which is no part of the name.
  const labelText = (node, label) => (label.contains(node) && node instanceof HTMLSelectElement ? label.innerText.replace(node.innerText, " ") : label.innerText);
  const nameOf = (node) => {
    const by = node.getAttribute("aria-labelledby")?.split(/\s+/).map((id) => document.getElementById(id)?.textContent).join(" ");
    const isButton = node instanceof HTMLInputElement && ["submit", "button", "reset", "image"].includes(node.type);
    // What the person sees comes first. A label that only a machine reads must not hide what a button really says.
    const heading = node instanceof HTMLAnchorElement ? node.querySelector("h1, h2, h3, h4, .title") : null;
    const seen = isField(node) || isButton || node instanceof HTMLSelectElement ? "" : clean(heading?.innerText) || clean(node.innerText, kindOf(node) === "row" ? 130 : 70);
    if (seen.length > 1) return seen;
    return clean(node.getAttribute("aria-label")) || clean(by) || clean([...(node.labels ?? [])].map((label) => labelText(node, label)).join(" "))
      || (isButton ? clean(node.value || node.alt) : "") || clean(node.placeholder) || (isField(node) ? "" : clean(node.innerText)) || clean(node.title)
      || clean(node.querySelector?.("img[alt], svg title")?.alt || node.querySelector?.("svg title")?.textContent) || clean(node.name || node.id, 30);
  };
  const isField = (node) => node.isContentEditable || node instanceof HTMLTextAreaElement
    || (node instanceof HTMLInputElement && !["submit", "button", "reset", "image", "checkbox", "radio", "range", "color", "file", "hidden"].includes(node.type))
    || ["textbox", "searchbox"].includes(node.getAttribute("role"));

  const isSearch = (node) => {
    const form = node.form ?? node.closest?.("form");
    if (node.type === "search" || node.getAttribute?.("role") === "searchbox" || node.closest?.("[role=search]") || form?.getAttribute("role") === "search") return true;
    if (!form) return /\b(search|query|q)\b/i.test(`${node.name ?? ""} ${node.placeholder ?? ""} ${node.getAttribute?.("aria-label") ?? ""}`);
    const fields = [...form.elements].filter((item) => isField(item) && item.type !== "hidden");
    return (form.method || "get").toLowerCase() === "get" && fields.length <= 1;
  };

  const riskOf = (node) => {
    if (node instanceof HTMLAnchorElement) return node.hasAttribute("download") ? "download" : /^(mailto|tel|sms|facetime)/i.test(node.protocol) ? "message" : "";
    const form = node.form ?? node.closest?.("form");
    const isSubmit = (node instanceof HTMLButtonElement && node.type === "submit") || (node instanceof HTMLInputElement && ["submit", "image"].includes(node.type));
    return form && isSubmit && !isSearch(node) ? "submit" : "";
  };

  const kindOf = (node) => {
    const role = node.getAttribute("role");
    if (node instanceof HTMLSelectElement) return "menu";
    if (isField(node)) return "field";
    if (node instanceof HTMLInputElement && ["checkbox", "radio"].includes(node.type)) return node.type;
    if (["checkbox", "radio", "switch", "tab", "option"].includes(role)) return role;
    if (["row", "treeitem", "listitem"].includes(role)) return "row";
    return node instanceof HTMLAnchorElement || role === "link" ? "link" : "button";
  };

  const all = (root, found = []) => {
    for (const node of root.querySelectorAll("*")) {
      if (node.matches(kinds)) found.push(node);
      if (node.shadowRoot) all(node.shadowRoot, found);
    }
    return found;
  };

  // Text that a person can't see is often written for a model.
  let readable = new WeakMap();
  const canRead = (node) => {
    if (!node || node === document.documentElement) return true;
    if (readable.has(node)) return readable.get(node);
    const style = getComputedStyle(node);
    const alpha = style.color.match(/rgba?\([^)]*[,/]\s*([\d.]+)\)$/), isClear = style.color.startsWith("rgba") && Number(alpha?.[1] ?? 1) < 0.15;
    const result = !isClear && style.visibility !== "hidden" && Number(style.opacity) > 0.15 && parseFloat(style.fontSize) > 6 && node.getAttribute("aria-hidden") !== "true" && canRead(node.parentElement);
    readable.set(node, result);
    return result;
  };

  const textNear = (root, limit) => {
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    const range = document.createRange();
    let text = "", count = 0, last = null;
    for (let node = walker.nextNode(); node && text.length < limit && count < 6000; node = walker.nextNode(), count++) {
      const parent = node.parentElement;
      if (!node.data.trim() || !parent || /^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE)$/.test(parent.tagName)) continue;
      range.selectNodeContents(node);
      const box = range.getBoundingClientRect();
      if (box.height < 7 || box.width < 4 || box.bottom < 0 || box.top > innerHeight + 500 || box.right < 0 || box.left > innerWidth || !canRead(parent)) continue;
      const block = parent.closest("p, li, h1, h2, h3, h4, tr, div, section, article");
      text += (block === last ? " " : "\n") + node.data.replace(/\s+/g, " ").trim();
      last = block;
    }
    return text.trim().slice(0, limit);
  };

  const flash = (node) => {
    const before = [node.style.outline, node.style.outlineOffset];
    node.style.outline = "2px solid #2F6BE6";
    node.style.outlineOffset = "2px";
    setTimeout(() => { [node.style.outline, node.style.outlineOffset] = before; }, 900);
  };

  const press = (node) => {
    // Without a click from a person, a new window would be blocked.
    const link = node.closest("a[target]");
    if (link) link.target = "_self";
    for (const type of ["pointerdown", "mousedown", "pointerup", "mouseup"]) {
      const Kind = type.startsWith("pointer") ? PointerEvent : MouseEvent;
      node.dispatchEvent(new Kind(type, { bubbles: true, cancelable: true, composed: true, view: window, button: 0 }));
    }
    node.click();
  };

  return {
    // What a search page found. Engines differ, but a result is always a link with a heading that leads to another site,
    // either directly or through the engine's own redirect.
    results(most, limit) {
      const own = location.hostname.split(".").slice(-2).join(".");
      const root = document.querySelector("#results, #search, #b_results, main, [role=main]") ?? document.body;
      const headingOf = (node) => node.querySelector("h1, h2, h3, h4, .title, [class*=title]") ?? (node.closest("h1, h2, h3, h4") ? node : null);
      const isOwn = (node) => `.${node.hostname}`.endsWith(`.${own}`);
      const addressOf = (node) => isOwn(node) ? node.href : node.href.split("#")[0];
      const isResult = (node) => /^https?:$/.test(node.protocol) && (!isOwn(node) || /^\/(go|url|ck|l)\b/.test(node.pathname)) && clean(headingOf(node)?.innerText).length > 2;
      const candidates = [...(root?.querySelectorAll("a[href]") ?? [])].filter(isResult);
      const links = [], seen = new Set();
      for (const node of candidates) {
        if (links.length >= most) break;
        const url = addressOf(node), title = clean(headingOf(node).innerText, 110);
        if (seen.has(url)) continue;
        // The words around the link, up to where the next result starts.
        let box = node;
        while (box.parentElement && box.parentElement !== root && !candidates.some((other) => addressOf(other) !== url && box.parentElement.contains(other))) box = box.parentElement;
        // A redirect hides where it leads, but the site is written above the title.
        const shown = box.innerText.match(/(?:https?:\/\/)?((?:[a-z0-9-]+\.)+[a-z]{2,})(?=\s*[›/\n]|\s*$)/im);
        const site = (isOwn(node) ? shown?.[1] ?? "" : node.hostname).toLowerCase().replace(/^www\./, "");
        const text = clean(box.innerText.replace(node.innerText, " "), 320);
        if (!site || /^(ad|sponsored)\b/i.test(text) || node.closest("[data-type=ad]")) continue;
        seen.add(url);
        links.push({ title, url, site, text });
      }
      return { links, text: (root?.innerText ?? "").trim().slice(0, limit), isReady: document.readyState !== "loading" };
    },

    // The words of a page that nobody looks at.
    text(limit) {
      const root = document.querySelector("article, main, [role=main]"), text = (root?.innerText ?? "").trim();
      return { text: (text.length > 400 ? text : document.body?.innerText ?? "").trim().slice(0, limit), isReady: document.readyState !== "loading" };
    },

    look(limit, most) {
      const dialog = [...document.querySelectorAll("dialog[open], [role=dialog], [aria-modal=true]")].filter((node) => node.getBoundingClientRect().height > 40 && getComputedStyle(node).visibility !== "hidden").pop();
      const root = dialog ?? document.body ?? document.documentElement;
      const seen = new Set();
      nodes = [];
      readable = new WeakMap();
      const items = [];
      // The page's own content first, then its menus. Logos and skip links lead nowhere useful.
      const isAside = (node) => Boolean(node.closest("header, nav, footer, aside, [role=navigation], [role=banner], [role=contentinfo]"));
      const found = all(root).filter((node) => !/^(skip to|back to top)|\blogo\b/i.test(nameOf(node))), aside = found.filter(isAside);
      for (const node of [...found.filter((node) => !isAside(node)), ...aside]) {
        if (items.length >= most) break;
        if (node.disabled || node.getAttribute("aria-disabled") === "true" || node.type === "hidden" || node.type === "file" || !isShown(node) || !canRead(node)) continue;
        const kind = kindOf(node), name = nameOf(node), href = node instanceof HTMLAnchorElement ? node.href : "";
        const key = `${kind}|${name}|${href}`;
        if (!name || (kind === "link" && seen.has(key))) continue;
        seen.add(key);
        const isSecret = node.type === "password" || /^(cc-|one-time-code|current-password|new-password)/.test(node.autocomplete ?? "");
        const value = isSecret ? "" : kind === "menu" ? clean(node.selectedOptions[0]?.text, 40) : kind === "field" ? clean(node.value ?? node.innerText, 60) : ["checkbox", "radio", "switch"].includes(kind) ? (node.checked || node.getAttribute("aria-checked") === "true" ? "on" : "off") : "";
        const choices = kind === "menu" ? [...node.options].slice(0, 12).map((option) => clean(option.text, 24)) : [];
        nodes.push(node);
        items.push({ kind, name, value, href, choices, risk: riskOf(node), isSecret, isSearch: kind === "field" && isSearch(node) });
      }
      const height = Math.max(document.documentElement.scrollHeight, 1);
      return { items, text: textNear(root, limit), hasMore: scrollY + innerHeight < height - 40, isDialog: Boolean(dialog), place: Math.round(scrollY) };
    },

    click(index) {
      const node = nodes[index];
      if (!node?.isConnected) return false;
      node.scrollIntoView({ block: "center", behavior: "instant" });
      flash(node);
      press(node);
      return true;
    },

    type(index, text, submits) {
      const node = nodes[index];
      if (!node?.isConnected) return false;
      node.scrollIntoView({ block: "center", behavior: "instant" });
      flash(node);
      node.focus();
      if (node.isContentEditable) {
        getSelection().selectAllChildren(node);
        document.execCommand("insertText", false, text);
      } else {
        const proto = node instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
        Object.getOwnPropertyDescriptor(proto, "value").set.call(node, text);
        node.dispatchEvent(new InputEvent("input", { bubbles: true, data: text, inputType: "insertText" }));
        node.dispatchEvent(new Event("change", { bubbles: true }));
      }
      if (submits && isSearch(node)) {
        const options = { key: "Enter", code: "Enter", keyCode: 13, which: 13, bubbles: true, cancelable: true, composed: true };
        const goesOn = node.dispatchEvent(new KeyboardEvent("keydown", options));
        node.dispatchEvent(new KeyboardEvent("keypress", options));
        node.dispatchEvent(new KeyboardEvent("keyup", options));
        if (goesOn) node.form?.requestSubmit();
      }
      return true;
    },

    choose(index, text) {
      const node = nodes[index];
      if (!(node instanceof HTMLSelectElement)) return "";
      const wanted = text.trim().toLowerCase();
      const options = [...node.options];
      const option = options.find((item) => item.text.trim().toLowerCase() === wanted) ?? options.find((item) => item.text.toLowerCase().includes(wanted));
      if (!option) return "";
      flash(node);
      node.value = option.value;
      node.dispatchEvent(new Event("input", { bubbles: true }));
      node.dispatchEvent(new Event("change", { bubbles: true }));
      return clean(option.text);
    },

    scroll() {
      const before = scrollY;
      scrollBy({ top: innerHeight * 0.85, behavior: "instant" });
      return Math.abs(scrollY - before) > 4;
    },
  };
})();
