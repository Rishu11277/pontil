// Pontil's smart hiding. Some ads can only be told apart by their words, their looks or their surroundings, which plain
// selectors cannot see. Filter lists describe those with extra steps, such as `.post:has-text(Sponsored):upward(2)`.
//
// Written for Pontil from the public documentation of the filter syntax. Runs apart from the page's own scripts.
function pontilHide(rules) {
  "use strict";
  const steps = ["has-text", "matches-css-before", "matches-css-after", "matches-css", "matches-attr", "matches-path", "matches-media", "matches-prop",
    "min-text-length", "others", "remove-attr", "remove-class", "remove", "style", "upward", "nth-ancestor", "watch-attr", "watch-attrs", "xpath", "shadow",
    "if-not", "if", "has", "not"];
  const plainInside = new Set(["has", "not"]);

  // ---- Reading rules

  /// The end of the bracket that opens at `start`, with quotes and expressions skipped.
  function closing(text, start) {
    let depth = 0, quote = "";
    for (let index = start; index < text.length; index++) {
      const letter = text[index];
      if (letter === "\\") { index++; continue; }
      if (quote) { if (letter === quote) quote = ""; continue; }
      if ((letter === '"' || letter === "'") && isPaired(text, index)) quote = letter;
      else if (letter === "(") depth++;
      else if (letter === ")" && --depth === 0) return index;
    }
    return -1;
  }
  const isPaired = (text, index) => text.indexOf(text[index], index + 1) !== -1 && /[=(,\s]/.test(text[index - 1] ?? "");
  function isPlain(selector) { try { document.createDocumentFragment().querySelector(selector); return true; } catch { return false; } }

  /// Splits a rule into plain selectors and named steps.
  function parse(text) {
    const tasks = [];
    let plain = "", index = 0;
    const flush = () => { if (plain.trim()) tasks.push(["select", plain]); plain = ""; };
    while (index < text.length) {
      const letter = text[index];
      if (letter === "\\") { plain += text.slice(index, index + 2); index += 2; continue; }
      if (letter === "[") {
        // Attribute values may hold anything, including text that looks like a step.
        const end = attributeEnd(text, index);
        plain += text.slice(index, end + 1);
        index = end + 1;
        continue;
      }
      const name = letter === ":" && steps.find((step) => text.startsWith(step + "(", index + 1));
      if (!name) { plain += letter; index++; continue; }
      const open = index + 1 + name.length, end = closing(text, open);
      if (end < 0) return null;
      const argument = text.slice(open + 1, end), whole = text.slice(index, end + 1);
      if (plainInside.has(name) && isPlain("*" + whole)) plain += whole;
      else {
        flush();
        const task = compile(name, argument.trim());
        if (!task) return null;
        tasks.push(task);
      }
      index = end + 1;
    }
    flush();
    return tasks;
  }
  function attributeEnd(text, start) {
    let quote = "";
    for (let index = start; index < text.length; index++) {
      const letter = text[index];
      if (letter === "\\") index++;
      else if (quote) { if (letter === quote) quote = ""; }
      else if (letter === '"' || letter === "'") quote = letter;
      else if (letter === "]") return index;
    }
    return text.length;
  }

  function expression(text, isWhole = false) {
    const quoted = /^(["'])(.*)\1$/s.exec(text), body = quoted ? quoted[2] : text;
    const found = /^\/(.+)\/([gimsuy]*)$/s.exec(body);
    try { if (found) return new RegExp(found[1], found[2].replace("g", "")); } catch { return null; }
    const escaped = body.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    return new RegExp(isWhole ? `^${escaped}$` : escaped);
  }
  function compile(name, argument) {
    switch (name) {
      case "has-text": { const test = expression(argument); return test && ["text", test]; }
      case "min-text-length": return ["length", Number(argument) || 0];
      case "matches-css": case "matches-css-before": case "matches-css-after": {
        let body = argument, pseudo = name === "matches-css" ? null : name.endsWith("before") ? "::before" : "::after";
        const named = /^(before|after),\s*/.exec(body);
        if (named) { pseudo = "::" + named[1]; body = body.slice(named[0].length); }
        const split = body.indexOf(":");
        const test = split > 0 && expression(body.slice(split + 1).trim(), true);
        return test && ["css", pseudo, body.slice(0, split).trim(), test];
      }
      case "matches-attr": {
        const parts = /^(\/.+?\/[a-z]*|"[^"]+"|'[^']+'|[^=]+)(?:=(.+))?$/s.exec(argument);
        const key = parts && expression(parts[1].trim(), true), value = parts?.[2] ? expression(parts[2].trim(), true) : /^/;
        return key && value && ["attribute", key, value];
      }
      case "matches-path": { const test = expression(argument); return test && ["path", test]; }
      case "matches-media": return ["media", argument];
      case "upward": case "nth-ancestor": return /^\d+$/.test(argument) ? ["up", Number(argument)] : isPlain(argument) ? ["closest", argument] : null;
      case "xpath": try { return ["xpath", document.createExpression(argument.replace(/^(["'])(.*)\1$/s, "$2"), null)]; } catch { return null; }
      case "has": case "if": { const inner = branches(argument); return inner && ["having", inner, true]; }
      case "not": case "if-not": { const inner = branches(argument); return inner && [name === "not" ? "unlike" : "having", inner, false]; }
      case "others": return ["others"];
      case "shadow": return ["shadow", argument];
      case "watch-attr": case "watch-attrs": return ["watch"];
      case "remove": return ["remove"];
      case "remove-attr": { const test = expression(argument, true); return test && ["remove-attribute", test]; }
      case "remove-class": { const test = expression(argument, true); return test && ["remove-class", test]; }
      case "style": return /url\(|\\|[{}]/i.test(argument) ? null : ["style", argument];
      default: return null;
    }
  }
  function branches(text) {
    const parts = [];
    let depth = 0, start = 0, quote = "";
    for (let index = 0; index <= text.length; index++) {
      const letter = text[index];
      if (quote) { if (letter === quote) quote = ""; if (letter !== undefined) continue; }
      if (letter === '"' || letter === "'") quote = letter;
      else if (letter === "(" || letter === "[") depth++;
      else if (letter === ")" || letter === "]") depth--;
      else if (letter === undefined || (letter === "," && depth === 0)) { parts.push(text.slice(start, index).trim()); start = index + 1; }
    }
    const parsed = parts.map(parse);
    return parsed.includes(null) ? null : parsed;
  }

  // ---- Finding elements

  function query(node, selector) {
    // After a step, a selector continues from the element that was found: `:upward(1) > .x`, `:has-text(a) + b`, `:upward(2).y`.
    const text = selector.trim(), isOwn = !/^[\s>+~]/.test(selector);
    try {
      if (node === document) return [...document.querySelectorAll(text)];
      if (node instanceof ShadowRoot) return [...node.querySelectorAll(text)];
      if (isOwn) {
        const simple = /^(?:[#.:[][^\s>+~]*|\*)$/.test(text);
        if (simple) return node.matches(text) ? [node] : [];
        const mark = "data-pontil-scope";
        node.setAttribute(mark, "");
        const found = [...(node.parentNode ?? node).querySelectorAll(`[${mark}]${text}`)];
        node.removeAttribute(mark);
        return found;
      }
      if (/^[+~]/.test(text)) {
        const place = [...(node.parentElement?.children ?? [])].indexOf(node) + 1;
        return place > 0 ? [...node.parentElement.querySelectorAll(`:scope > :nth-child(${place}) ${text}`)] : [];
      }
      return [...node.querySelectorAll(`:scope ${text}`)];
    } catch { return []; }
  }

  const filters = {
    select: (nodes, selector) => nodes.flatMap((node) => query(node, selector)),
    text: (nodes, test) => nodes.filter((node) => test.test(node.textContent)),
    length: (nodes, least) => nodes.filter((node) => node.textContent.length >= least),
    css: (nodes, pseudo, name, test) => nodes.filter((node) => { const style = getComputedStyle(node, pseudo); return test.test(style.getPropertyValue(name) || style[name] || ""); }),
    attribute: (nodes, key, value) => nodes.filter((node) => [...node.attributes].some((item) => key.test(item.name) && value.test(item.value))),
    path: (nodes, test) => (test.test(location.pathname + location.search) ? nodes : []),
    media: (nodes, condition) => (matchMedia(condition).matches ? nodes : []),
    up: (nodes, count) => nodes.map((node) => { for (let step = 0; step < count && node; step++) node = node.parentElement; return node; }).filter(isMovable),
    closest: (nodes, selector) => nodes.map((node) => node.parentElement?.closest(selector)).filter(isMovable),
    xpath: (nodes, path) => nodes.flatMap((node) => {
      const found = path.evaluate(node === document ? document : node, XPathResult.ORDERED_NODE_SNAPSHOT_TYPE), list = [];
      for (let index = 0; index < found.snapshotLength; index++) if (found.snapshotItem(index) instanceof Element) list.push(found.snapshotItem(index));
      return list;
    }),
    having: (nodes, inner, wanted) => nodes.filter((node) => inner.some((tasks) => run(tasks, [node], true).length > 0) === wanted),
    unlike: (nodes, inner) => nodes.filter((node) => !inner.some((tasks) => run(tasks, [tasks[0]?.[0] === "select" ? document : node]).includes(node))),
    others: (nodes) => {
      const kept = new Set();
      for (const node of nodes) { for (let up = node; up; up = up.parentElement) kept.add(up); node.querySelectorAll("*").forEach((child) => kept.add(child)); }
      const found = [];
      for (const node of kept) for (const sibling of node.parentElement?.children ?? []) if (!kept.has(sibling) && !/^(HEAD|SCRIPT|STYLE|LINK|META)$/.test(sibling.tagName)) found.push(sibling);
      return found;
    },
    shadow: (nodes, selector) => nodes.flatMap((node) => (node.shadowRoot ? query(node.shadowRoot, selector) : [])),
    watch: (nodes) => nodes,
  };
  /// Climbing too far would hide the whole page.
  const isMovable = (node) => node && node !== document.documentElement && node !== document.body;

  function run(tasks, start, isInside = false) {
    let nodes = start, isFirst = isInside;
    for (const [name, ...rest] of tasks) {
      if (!filters[name]) continue;
      // Inside `:has(…)` a selector looks below the element.
      nodes = isFirst && name === "select" ? nodes.flatMap((node) => query(node, /^[\s>+~]/.test(rest[0]) ? rest[0] : " " + rest[0])) : filters[name](nodes, ...rest);
      isFirst = false;
      if (nodes.length === 0) return nodes;
    }
    return [...new Set(nodes)];
  }

  // ---- Acting on them

  const mark = "data-p" + Math.random().toString(36).slice(2, 10);
  let hidden = new Set(), styleCount = 0;
  const sheet = new CSSStyleSheet();
  sheet.replaceSync(`[${mark}~="h"]{display:none!important}`);
  const styleNames = new Map();
  function addSheet() { if (!document.adoptedStyleSheets.includes(sheet)) document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet]; }

  const compiled = rules.map((text) => {
    const tasks = parse(text);
    if (!tasks) return null;
    const action = tasks.find(([name]) => ["remove", "remove-attribute", "remove-class", "style"].includes(name)) ?? ["hide"];
    return { text, tasks, action, isWatching: /matches-attr|watch-attr|\[/.test(text) };
  }).filter(Boolean);

  function apply() {
    const next = new Set();
    for (const rule of compiled) {
      let nodes;
      try { nodes = run(rule.tasks, [document]); } catch { continue; }
      const [action, argument] = rule.action;
      for (const node of nodes) {
        if (!(node instanceof Element)) continue;
        if (action === "hide") { next.add(node); if (!hidden.has(node)) node.setAttribute(mark, "h"); }
        else if (action === "remove") node.remove();
        else if (action === "remove-attribute") { for (const item of [...node.attributes]) if (argument.test(item.name)) node.removeAttribute(item.name); }
        else if (action === "remove-class") { for (const name of [...node.classList]) if (argument.test(name)) node.classList.remove(name); }
        else {
          if (!styleNames.has(argument)) { styleNames.set(argument, "s" + ++styleCount); sheet.insertRule(`[${mark}~="s${styleCount}"]{${argument}}`); }
          const name = styleNames.get(argument), old = node.getAttribute(mark) ?? "";
          if (!old.split(" ").includes(name)) node.setAttribute(mark, (old + " " + name).trim());
        }
      }
    }
    // Pages reuse elements. One that no longer matches is shown again.
    for (const node of hidden) if (!next.has(node)) node.removeAttribute(mark);
    hidden = next;
    addSheet();
  }

  let isWaiting = false, spent = 0;
  function schedule() {
    if (isWaiting) return;
    isWaiting = true;
    // Slow pages are checked less often, so hiding never takes more than a small part of the time.
    setTimeout(() => {
      isWaiting = false;
      const start = performance.now();
      apply();
      observer.takeRecords();
      spent = performance.now() - start;
    }, Math.min(Math.max(16, spent * 8), 1000));
  }
  const observer = new MutationObserver(schedule);
  if (compiled.length === 0) return 0;
  apply();
  observer.observe(document, { childList: true, subtree: true, characterData: true, attributes: compiled.some((rule) => rule.isWatching) });
  document.addEventListener("DOMContentLoaded", schedule);
  window.addEventListener("load", schedule);
  return compiled.length;
}
