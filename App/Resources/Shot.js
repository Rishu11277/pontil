// Lets the person choose a part of a page for a screenshot. Loaded only when they ask for it.
(() => {
  "use strict";
  if (globalThis.pontilShot) return pontilShot.start();
  const post = (message) => webkit.messageHandlers.pontil.postMessage({ type: "shot", ...message });

  // Like the picker's frame, this lives in a closed shadow root on top of everything. It also takes all clicks.
  let host, frame, area = null, from = null, last = null, scrolling = 0;
  const build = () => {
    host = document.createElement("div");
    host.style.cssText = "all: initial !important; position: fixed !important; inset: 0 !important; z-index: 2147483647 !important; cursor: crosshair !important; overflow: clip !important; touch-action: none !important;";
    const root = host.attachShadow({ mode: "closed" });
    const style = new CSSStyleSheet();
    style.replaceSync(".f { position: fixed; outline: 2px solid rgb(47 107 230); } .f.near { background: rgb(47 107 230 / .16); } .f.chosen { box-shadow: 0 0 0 300vmax rgb(0 0 0 / .36); }");
    root.adoptedStyleSheets = [style];
    frame = root.appendChild(document.createElement("div"));
    document.documentElement.append(host);
  };

  const page = () => {
    const root = document.scrollingElement ?? document.documentElement;
    return { width: Math.max(root.scrollWidth, innerWidth), height: Math.max(root.scrollHeight, innerHeight) };
  };
  const clip = (box) => {
    const { width, height } = page(), x = Math.max(0, box.x), y = Math.max(0, box.y);
    return { x, y, width: Math.min(box.x + box.width, width) - x, height: Math.min(box.y + box.height, height) - y };
  };
  const boxOf = (node) => { const box = node.getBoundingClientRect(); return clip({ x: box.left + scrollX, y: box.top + scrollY, width: box.width, height: box.height }); };
  const draw = (box, kind) => {
    frame.className = box ? `f ${kind}` : "";
    if (box) Object.assign(frame.style, { left: box.x - scrollX + "px", top: box.y - scrollY + "px", width: box.width + "px", height: box.height + "px" });
  };
  const tell = (isWhole = false) => { draw(area, "chosen"); post({ width: area.width, height: area.height, isWhole }); };
  const at = (event) => document.elementsFromPoint(event.clientX, event.clientY).find((node) => node !== host && node !== document.documentElement);
  const swallow = (event) => { event.preventDefault(); event.stopImmediatePropagation(); };

  function drag() {
    const x = last.x + scrollX, y = last.y + scrollY;
    draw(clip({ x: Math.min(from.x, x), y: Math.min(from.y, y), width: Math.abs(x - from.x), height: Math.abs(y - from.y) }), "chosen");
  }
  const listeners = {
    pointermove(event) {
      if (from) {
        last = { x: event.clientX, y: event.clientY };
        const edge = last.y < 24 ? -1 : last.y > innerHeight - 24 ? 1 : 0;
        if (edge && !scrolling) scrolling = setInterval(() => { scrollBy(0, (last.y < 24 ? -1 : 1) * 14); drag(); }, 16);
        if (!edge) { clearInterval(scrolling); scrolling = 0; }
        drag();
      } else if (!area) {
        const node = at(event);
        draw(node && boxOf(node), "near");
      }
    },
    pointerdown(event) {
      swallow(event);
      if (event.button !== 0) return;
      try { host.setPointerCapture(event.pointerId); } catch {}
      last = { x: event.clientX, y: event.clientY };
      from = { x: last.x + scrollX, y: last.y + scrollY, node: at(event) };
      area = null;
    },
    pointerup(event) {
      swallow(event);
      if (!from) return;
      clearInterval(scrolling); scrolling = 0;
      const x = event.clientX + scrollX, y = event.clientY + scrollY, start = from;
      from = null;
      // A click takes the thing under the pointer, a drag takes what it covers.
      if (Math.abs(x - start.x) > 5 || Math.abs(y - start.y) > 5) area = clip({ x: Math.min(start.x, x), y: Math.min(start.y, y), width: Math.abs(x - start.x), height: Math.abs(y - start.y) });
      else area = start.node ? boxOf(start.node) : null;
      if (area && area.width >= 1 && area.height >= 1) tell(); else { area = null; draw(null); }
    },
    click: swallow, mousedown: swallow, mouseup: swallow, auxclick: swallow, dblclick: swallow, contextmenu: swallow,
    keydown(event) {
      if (event.key === "Escape") { swallow(event); stop(); post({ isDone: true }); }
      else if (area && event.key === "Enter") { swallow(event); post({ isAccepted: true }); }
    },
    scroll() { if (area && !from) draw(area, "chosen"); },
  };
  const change = (method) => { for (const [name, run] of Object.entries(listeners)) window[method](name, run, true); };
  const settled = () => new Promise((done) => { requestAnimationFrame(() => requestAnimationFrame(done)); setTimeout(done, 250); });

  function start() { stop(); build(); change("addEventListener"); }
  function stop() { change("removeEventListener"); clearInterval(scrolling); scrolling = 0; host?.remove(); area = null; from = null; }
  globalThis.pontilShot = {
    start, stop,
    choose(isWhole) {
      area = isWhole ? { x: 0, y: 0, ...page() } : clip({ x: scrollX, y: scrollY, width: document.documentElement.clientWidth, height: document.documentElement.clientHeight || innerHeight });
      tell(isWhole);
    },
    /// Takes the frame away for the picture and says where everything is.
    async hide() {
      if (!area) return null;
      const size = page(), place = { ...area, scrollX, scrollY, viewWidth: innerWidth, viewHeight: innerHeight, pageWidth: size.width, pageHeight: size.height };
      host.remove();
      await settled();
      return place;
    },
    show() { if (host) { document.documentElement.append(host); draw(area, "chosen"); } },
  };
  start();
})();
