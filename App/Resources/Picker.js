// Lets the person point at something on a page and hide it for good. Loaded only when they ask for it.
(() => {
  "use strict";
  if (globalThis.pontilPicker) return pontilPicker.start();
  const post = (message) => webkit.messageHandlers.pontil.postMessage({ type: "pick", ...message });

  // The frame lives in a closed shadow root on top of everything, where neither the page nor its styles can reach it.
  let host, frame, chain = [], level = 0, matchesAll = false, isChosen = false;
  const build = () => {
    host = document.createElement("div");
    host.style.cssText = "all: initial !important; position: fixed !important; inset: 0 !important; z-index: 2147483647 !important; pointer-events: none !important;";
    const root = host.attachShadow({ mode: "closed" });
    const style = new CSSStyleSheet();
    style.replaceSync(".f { position: fixed; border-radius: 8px; box-sizing: border-box; background: rgb(47 107 230 / .16); border: 2px solid rgb(47 107 230); transition: all .09s ease-out; } .f.chosen { background: rgb(47 107 230 / .30); }");
    root.adoptedStyleSheets = [style];
    frame = root.appendChild(document.createElement("div"));
    document.documentElement.append(host);
  };

  // ---- Naming an element

  const isStable = (name) => /^[a-z_-][\w-]{1,40}$/i.test(name) && !/\d{3,}|[a-z]\d+[a-z]\d*|^(css|sc|jsx|jss|emotion|styled|svelte|_)-?[\w]{4,}$/i.test(name) && !/^(is-|has-|active|open|show|visible|hover|focus|selected|loaded|hidden|current)/i.test(name);
  const count = (selector) => { try { return document.querySelectorAll(selector).length; } catch { return 0; } };
  function describe(node) {
    if (node.id && isStable(node.id) && count("#" + CSS.escape(node.id)) === 1) return "#" + CSS.escape(node.id);
    const tag = node.localName, classes = [...node.classList].filter(isStable).slice(0, 3);
    let text = tag + classes.map((name) => "." + CSS.escape(name)).join("");
    if (classes.length === 0) {
      const known = ["data-testid", "data-test-id", "data-component", "data-ad", "aria-label", "role", "name"].find((name) => { const value = node.getAttribute(name); return value && value.length < 60 && !/\d{4,}/.test(value); });
      if (known) text += `[${known}=${JSON.stringify(node.getAttribute(known))}]`;
      else if (tag === "iframe" && node.src) try { text += `[src^=${JSON.stringify(new URL(node.src).origin)}]`; } catch {}
    }
    return text;
  }
  /// One selector for this element alone, and one for everything like it.
  function selectors(node) {
    const similar = describe(node), hasName = (selector) => /[#.[]/.test(selector);
    let exact = similar;
    // A bare `p` may be the only one here, but it would hide every paragraph on the site's other pages.
    for (let up = node; (count(exact) !== 1 || !hasName(exact)) && up.parentElement && up !== document.body; up = up.parentElement) {
      const parent = up.parentElement;
      const own = up === node ? similar : describe(up), place = [...parent.children].filter((child) => child.localName === up.localName).indexOf(up) + 1;
      const step = parent.querySelectorAll(`:scope > ${own}`).length > 1 || own === up.localName ? `${own}:nth-of-type(${place})` : own;
      exact = up === node ? step : `${step} > ${exact}`;
      if (exact.startsWith("#")) break;
    }
    return { exact, similar, count: hasName(similar) ? count(similar) : 1 };
  }

  // ---- Pointing

  const isMeasurable = (node) => node && node !== document.documentElement && node !== document.body && node !== host;
  function draw(node) {
    if (!node) { frame.className = ""; return; }
    const box = node.getBoundingClientRect();
    frame.className = isChosen ? "f chosen" : "f";
    Object.assign(frame.style, { left: box.left + "px", top: box.top + "px", width: box.width + "px", height: box.height + "px" });
  }
  function choose(node) {
    // Wrappers of the same size look the same, so one press on "bigger" should always show a difference.
    chain = [];
    let last = null;
    for (let up = node; isMeasurable(up); up = up.parentElement) {
      const box = up.getBoundingClientRect(), size = `${Math.round(box.width)}x${Math.round(box.height)}`;
      if (size === last) chain[chain.length - 1] = up; else chain.push(up);
      last = size;
    }
    level = 0;
    isChosen = chain.length > 0;
    tell();
  }
  function tell() {
    const node = chain[level];
    draw(node);
    if (!node) return;
    const names = selectors(node);
    if (names.count < 2) matchesAll = false;
    post({ isChosen: true, selector: matchesAll ? names.similar : names.exact, count: names.count, isSmallest: level === 0, isLargest: level === chain.length - 1 });
  }

  const swallow = (event) => { event.preventDefault(); event.stopImmediatePropagation(); };
  const at = (event) => document.elementsFromPoint(event.clientX, event.clientY).find(isMeasurable);
  const listeners = {
    pointermove(event) { if (!isChosen) draw(at(event)); },
    pointerdown(event) { swallow(event); choose(at(event)); },
    click: swallow, mousedown: swallow, mouseup: swallow, pointerup: swallow, auxclick: swallow, dblclick: swallow, contextmenu: swallow,
    keydown(event) {
      if (event.key === "Escape") { swallow(event); stop(); post({ isDone: true }); }
      else if (isChosen && event.key === "ArrowUp") { swallow(event); move(1); }
      else if (isChosen && event.key === "ArrowDown") { swallow(event); move(-1); }
      else if (isChosen && event.key === "Enter") { swallow(event); post({ isAccepted: true }); }
    },
    scroll() { draw(chain[level]); },
  };
  const change = (method) => { for (const [name, run] of Object.entries(listeners)) window[method](name, run, true); };

  function move(step) { level = Math.min(Math.max(level + step, 0), chain.length - 1); tell(); }
  function stop() { change("removeEventListener"); host?.remove(); chain = []; isChosen = false; }
  function start() { stop(); matchesAll = false; build(); change("addEventListener"); }
  globalThis.pontilPicker = { start, stop, move, matchAll(all) { matchesAll = all; tell(); } };
  start();
})();
