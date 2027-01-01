// Hands a page's sentences to Pontil and puts the translations in their place. Loaded only when a page is translated.
// It only ever changes text. Links, buttons and everything a page attached to them stay as they are.
(() => {
  "use strict";
  if (globalThis.pontilTranslate) return;
  const inline = new Set(["A", "ABBR", "B", "BDI", "BDO", "CITE", "DEL", "DFN", "EM", "FONT", "I", "INS", "MARK", "Q", "S", "SMALL", "SPAN", "STRONG", "SUB", "SUP", "TIME", "U", "WBR"]);
  const silent = new Set(["SCRIPT", "STYLE", "NOSCRIPT", "TEMPLATE", "CODE", "PRE", "KBD", "SAMP", "TEXTAREA", "SVG", "MATH", "CANVAS", "VIDEO", "AUDIO", "IFRAME", "OBJECT"]);
  const isSilent = (node) => silent.has(node.tagName.toUpperCase()) || node.isContentEditable || node.getAttribute("translate") === "no" || node.classList.contains("notranslate");
  const hasWords = (text) => /\p{L}{2}|[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]/u.test(text);

  const sentences = new Map(), known = new WeakSet();
  let count = 0, waiting = [], isOn = true;

  /// A sentence can run through several pieces of text, for example around a link.
  function add(nodes) {
    if (!nodes.some((node) => hasWords(node.data))) return;
    while (nodes.length && !nodes[0].data.trim()) nodes.shift();
    while (nodes.length && !nodes.at(-1).data.trim()) nodes.pop();
    for (const node of nodes) known.add(node);
    const id = ++count;
    sentences.set(id, { nodes, original: nodes.map((node) => node.data), translated: null });
    waiting.push(id);
  }
  function collect(root) {
    let group = [];
    const close = () => { if (group.length) add(group); group = []; };
    const walk = (node) => {
      for (const child of node.childNodes) {
        if (child.nodeType === 3) {
          if (!known.has(child) && (group.length || child.data.trim())) group.push(child);
        } else if (child.nodeType === 1) {
          if (isSilent(child)) { if (child.tagName !== "CODE") close(); continue; }
          const isPart = inline.has(child.tagName) && getComputedStyle(child).display === "inline";
          if (!isPart) close();
          walk(child);
          if (child.shadowRoot) walk(child.shadowRoot);
          if (!isPart) close();
        }
      }
    };
    if (root.nodeType === 3) { if (!known.has(root) && root.parentElement && !root.parentElement.closest("script,style,noscript,textarea,code,pre")) add([root]); } else if (!isSilent(root)) { walk(root); close(); }
  }

  /// What the person can see comes first.
  const distance = (id) => {
    const node = sentences.get(id)?.nodes[0]?.parentElement;
    if (!node?.isConnected) return Infinity;
    const box = node.getBoundingClientRect();
    if (!box.width && !box.height) return 1e9;
    return box.bottom < 0 ? 1e6 - box.bottom : box.top > innerHeight ? box.top : 0;
  };
  function show(sentence, pieces) {
    sentence.nodes.forEach((node, place) => {
      const old = sentence.original[place];
      let text = pieces[place] ?? "";
      // The spaces around a piece belong to the page, not to the sentence.
      if (pieces === sentence.original) { node.data = old; return; }
      if (place === 0) text = old.match(/^\s*/)[0] + text.trimStart();
      if (place === sentence.nodes.length - 1) text = text.trimEnd() + old.match(/\s*$/)[0];
      node.data = text;
    });
  }

  let timer = 0, added = new Set();
  const observer = new MutationObserver((changes) => {
    for (const change of changes) {
      if (change.type === "characterData") { if (!known.has(change.target)) added.add(change.target); } else for (const node of change.addedNodes) if (node.nodeType === 1 || node.nodeType === 3) added.add(node);
    }
    if (!added.size || timer) return;
    timer = setTimeout(() => {
      timer = 0;
      const nodes = [...added];
      added = new Set();
      for (const node of nodes) if (node.isConnected && !(node.parentNode && nodes.includes(node.parentNode))) collect(node);
      if (waiting.length && isOn) webkit.messageHandlers.pontil.postMessage({ type: "translate-more" });
    }, 250);
  });

  globalThis.pontilTranslate = {
    /// The next sentences to translate, each in its pieces.
    next(limit) {
      const order = new Map(waiting.map((id) => [id, distance(id)]));
      waiting.sort((a, b) => order.get(a) - order.get(b));
      const batch = [];
      let size = 0;
      while (waiting.length && batch.length < limit && size < 4000) {
        const id = waiting.shift(), sentence = sentences.get(id);
        if (!sentence.nodes.every((node) => node.isConnected)) { sentences.delete(id); continue; }
        const pieces = sentence.original.map((text) => text.replace(/\s+/g, " "));
        size += pieces.join("").length;
        batch.push({ id, pieces });
      }
      return batch;
    },
    put(list) {
      for (const { id, pieces } of list) {
        const sentence = sentences.get(id);
        // The page may have written something else there meanwhile.
        if (!sentence || !sentence.nodes.every((node, place) => node.data === sentence.original[place])) continue;
        sentence.translated = pieces;
        if (isOn) show(sentence, pieces);
      }
    },
    turn(on) {
      isOn = on;
      for (const sentence of sentences.values()) if (sentence.translated) show(sentence, on ? sentence.translated : sentence.original);
    },
  };
  if (document.body) collect(document.body);
  observer.observe(document, { childList: true, subtree: true, characterData: true });
})();
