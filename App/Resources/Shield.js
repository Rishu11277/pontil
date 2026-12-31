// Pontil's page fixes. Filter lists name a fix and its arguments, such as `set, adsBlocked, false`, and this file carries
// them out inside the page before the page's own scripts run. It is added only to sites that a list has fixes for.
//
// Written for Pontil from the public documentation of the filter syntax.
function pontilShield(calls) {
  "use strict";
  const page = window;
  const { Reflect: reflect, JSON: json, RegExp: Expression } = page;
  const parseJSON = json.parse.bind(json), writeJSON = json.stringify.bind(json);
  const later = page.setTimeout.bind(page), every = page.setInterval.bind(page), stopEvery = page.clearInterval.bind(page);
  const toText = Function.prototype.toString;
  const define = Object.defineProperty, describe = Object.getOwnPropertyDescriptor;
  const NativeXHR = page.XMLHttpRequest;

  // ---- Matching

  const escape = (text) => text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  function expression(text, flags = "") {
    const found = /^\/(.+)\/([gimsuy]*)$/s.exec(text);
    try { return found ? new Expression(found[1], found[2] || flags) : new Expression(escape(text), flags); } catch { return /^\b$/; }
  }
  /// Turns `text`, `/expression/`, `!text` or nothing into a test. Nothing matches everything.
  function matcher(text = "") {
    if (text === "" || text === "*") return () => true;
    const negated = text[0] === "!", wanted = expression(negated ? text.slice(1) : text);
    return (value) => { wanted.lastIndex = 0; return wanted.test(String(value)) !== negated; };
  }
  function source(value) {
    try { return typeof value === "function" ? toText.call(value) : String(value); } catch { return ""; }
  }
  function delayMatcher(text) {
    if (text === undefined || text === "" || text === "*") return () => true;
    const negated = text[0] === "!", body = negated ? text.slice(1) : text, [low, high] = body.split("-");
    const from = low === "" ? 0 : Number(low), to = body.includes("-") ? (high === "" ? Infinity : Number(high)) : from;
    if (Number.isNaN(from)) return () => true;
    return (delay) => (Number(delay || 0) >= from && Number(delay || 0) <= to) !== negated;
  }
  /// Named options come last, as `name, value` pairs.
  function options(args, start) {
    const found = {};
    for (let index = start; index < args.length; index += 2) if (args[index]) found[args[index]] = args[index + 1] ?? "";
    return found;
  }
  function stackMatches(needle) {
    if (!needle) return true;
    const here = page.location.href.split("#")[0];
    const lines = (new Error().stack || "").split("\n").slice(1).map((line) => (line.includes(here) ? line.replace(here, "inlineScript") : line.replace(/@(?:user-script|)[:\d]*$/, "@injectedScript")));
    return matcher(needle)(lines.join("\n"));
  }

  // ---- Stopping scripts

  const token = "pontil" + Math.random().toString(36).slice(2);
  let isQuiet = false;
  function stop() {
    if (!isQuiet) {
      isQuiet = true;
      page.addEventListener("error", (event) => { if (String(event.message).includes(token)) { event.preventDefault(); event.stopImmediatePropagation(); } }, true);
    }
    throw new ReferenceError(token);
  }

  /// Watches `a.b.c` from the first part on, also when the page creates `a` or `b` later.
  function watch(chain, makeDescriptor) {
    const install = (owner, parts) => {
      const [name, ...rest] = parts;
      if (rest.length === 0) {
        const old = describe(owner, name);
        if (old && old.configurable === false) return;
        const descriptor = makeDescriptor(owner, name, old);
        if (descriptor) try { define(owner, name, { configurable: true, enumerable: old?.enumerable ?? true, ...descriptor }); } catch {}
        return;
      }
      let value;
      try { value = owner[name]; } catch { return; }
      if (value !== null && (typeof value === "object" || typeof value === "function")) return install(value, rest);
      const old = describe(owner, name);
      if (old && old.configurable === false) return;
      try {
        define(owner, name, {
          configurable: true, enumerable: true,
          get: () => value,
          set(next) {
            value = next;
            if (next !== null && (typeof next === "object" || typeof next === "function")) install(next, rest);
          },
        });
      } catch {}
    };
    install(page, chain.split("."));
  }
  function resolve(chain) {
    const parts = chain.split("."), name = parts.pop();
    let owner = page;
    for (const part of parts) { owner = owner?.[part]; if (owner === undefined || owner === null) return null; }
    return { owner, name, value: owner[name] };
  }
  /// Replaces a function with one that sees each call first, and still looks like the original to the page.
  function wrap(chain, apply, construct) {
    const target = resolve(chain);
    if (!target || typeof target.value !== "function") return;
    const handler = { get: (object, key) => (key === "toString" ? toText.bind(object) : reflect.get(object, key)) };
    if (apply) handler.apply = apply;
    if (construct) handler.construct = construct;
    const proxy = new Proxy(target.value, handler);
    try { target.owner[target.name] = proxy; } catch {}
    if (target.owner[target.name] !== proxy) try { define(target.owner, target.name, { configurable: true, writable: true, value: proxy }); } catch {}
  }

  function onReady(run, when = "interactive") {
    const ranks = { loading: 1, asap: 1, interactive: 2, end: 2, 2: 2, complete: 3, idle: 3, 3: 3 };
    const wanted = ranks[when] ?? 2, now = () => ranks[document.readyState] >= wanted;
    if (now()) return run();
    const check = () => { if (now()) { document.removeEventListener("readystatechange", check); run(); } };
    document.addEventListener("readystatechange", check);
  }
  /// Runs now and again whenever the page changes, at most once a frame.
  function onChanges(run, attributes = false) {
    let isWaiting = false;
    const start = () => {
      run();
      new MutationObserver(() => {
        if (isWaiting) return;
        isWaiting = true;
        later(() => { isWaiting = false; run(); }, 20);
      }).observe(document.documentElement || document, { childList: true, subtree: true, attributes });
    };
    document.documentElement ? start() : onReady(start);
  }
  const all = (selector, root = document) => { try { return [...root.querySelectorAll(selector)]; } catch { return []; } };

  // ---- Values

  const nothing = function () {};
  function constant(text, trusted) {
    const fixed = {
      undefined: undefined, false: false, true: true, null: null, "''": "", '""': "", "": "", yes: "yes", no: "no", NaN: NaN,
      noopFunc: nothing, trueFunc: () => true, falseFunc: () => false, throwFunc: () => { throw ""; },
      noopCallbackFunc: () => nothing, noopPromiseResolve: () => Promise.resolve(new Response()), noopPromiseReject: () => Promise.reject(),
      emptyArr: [], "[]": [], emptyObj: {}, "{}": {},
    };
    if (Object.hasOwn(fixed, text)) return { value: fixed[text] };
    if (trusted) {
      if (/^[[{"]/.test(text)) try { const parsed = parseJSON(text); return { value: parsed && typeof parsed === "object" && "value" in parsed ? parsed.value : parsed }; } catch {}
      return { value: /^-?\d+(\.\d+)?$/.test(text) ? Number(text) : fill(text) };
    }
    if (/^-?\d+(\.\d+)?$/.test(text) && Math.abs(Number(text)) <= 0x7fff) return { value: Number(text) };
    return null;
  }
  const fill = (text) => text.replaceAll("$now$", String(Date.now())).replaceAll("$currentDate$", new Date().toString()).replaceAll("$currentISODate$", new Date().toISOString());
  /// Words that sites use to remember a choice. Lists that are not trusted may only store these.
  const isPlainValue = (text) => /^(|true|false|yes|no|y|n|ok|on|off|t|f|accept(ed)?|reject(ed)?|allow(ed)?|den(y|ied)|necessary|required|essential|functional|none|all|hide|hidden|closed?|dismiss(ed)?|done|enabled?|disabled?|checked|unchecked|undefined|null|\{\}|\[\]|""|''|\$remove\$|-?\d{1,5})$/i.test(text);

  // ---- Editing data

  /// Finds places such as `a.[].b`, `a.*.b` and `a.[-].b`. `[-]` and `{-}` remove the element that contains the rest.
  function prunePath(object, path, isDryRun) {
    let found = false;
    const visit = (value, parts) => {
      if (value === null || typeof value !== "object") return false;
      const [part, ...rest] = parts;
      if (part === "[-]" || part === "{-}") {
        const keys = Object.keys(value).reverse();
        for (const key of keys) {
          const matches = rest.length === 0 || contains(value[key], rest);
          if (!matches) continue;
          found = true;
          if (isDryRun) return true;
          Array.isArray(value) ? value.splice(Number(key), 1) : delete value[key];
        }
        return found;
      }
      if (part === "[]" || part === "{}" || part === "*") {
        if (part === "[]" && !Array.isArray(value)) return false;
        for (const key of Object.keys(value)) {
          if (rest.length === 0) { found = true; if (!isDryRun) delete value[key]; } else visit(value[key], rest);
        }
        return found;
      }
      if (!Object.hasOwn(value, part)) return false;
      if (rest.length > 0) return visit(value[part], rest);
      found = true;
      if (!isDryRun) delete value[part];
      return true;
    };
    const contains = (value, parts) => {
      if (value === null || typeof value !== "object") return false;
      const [part, ...rest] = parts;
      const keys = part === "[]" || part === "{}" || part === "*" ? Object.keys(value) : Object.hasOwn(value, part) ? [part] : [];
      return keys.some((key) => rest.length === 0 || contains(value[key], rest));
    };
    visit(object, path.split("."));
    return found;
  }
  function pruner(prune = "", needed = "", stack = "") {
    const paths = prune.split(/ +/).filter(Boolean), required = needed.split(/ +/).filter(Boolean);
    return (object) => {
      if (object === null || typeof object !== "object" || !stackMatches(stack)) return object;
      if (!required.every((path) => prunePath(object, path, true))) return object;
      for (const path of paths) prunePath(object, path, false);
      return object;
    };
  }

  /// The path syntax that lists use to remove or change parts of data: `..node[?.type=="Ad"]` or `.config.ads=false`.
  /// Tests in brackets are about the value found so far, so they can follow each other.
  function editor(query) {
    const [path, change] = splitChange(query.trim().replace(/^v2:/, ""));
    const steps = parseSteps(path);
    return (object) => {
      if (object === null || typeof object !== "object" || !steps) return 0;
      const places = follow([[{ root: object }, "root"]], steps, change?.kind === "=");
      for (const [owner, key] of places.reverse()) {
        if (!change) { Array.isArray(owner) ? owner.splice(Number(key), 1) : delete owner[key]; continue; }
        const value = change.value && typeof change.value === "object" ? parseJSON(writeJSON(change.value)) : change.value;
        if (change.kind === "=") owner[key] = value;
        else if (change.kind === "+=" && owner[key] && typeof owner[key] === "object") Object.assign(owner[key], value);
        else if (change.kind === "repl" && typeof owner[key] === "string") owner[key] = owner[key].replace(change.from, change.to);
      }
      return places.length;
    };
  }
  /// Walks over text with everything in quotes, brackets and expressions skipped.
  function scan(text, start, visit) {
    let depth = 0, quote = "";
    for (let index = start; index < text.length; index++) {
      const letter = text[index];
      if (letter === "\\") { index++; continue; }
      if (quote) { if (letter === quote) quote = ""; continue; }
      if (letter === '"' || letter === "'") { quote = letter; continue; }
      if (letter === "/" && /[.=]/.test(text[index - 1] ?? "")) { quote = "/"; continue; }
      if (letter === "[") depth++;
      if (letter === "]") depth--;
      if (visit(letter, depth, index)) return index;
    }
    return text.length;
  }
  function splitChange(text) {
    const place = scan(text, 0, (letter, depth) => letter === "=" && depth === 0);
    if (place === text.length) return [text, null];
    const isAdding = text[place - 1] === "+", path = text.slice(0, isAdding ? place - 1 : place), value = text.slice(place + 1);
    const replace = /^repl\((.+)\)$/s.exec(value);
    try {
      if (replace) {
        const rule = parseJSON(replace[1]), body = rule.regex?.replace(/^\/(.+)\/$/s, "$1");
        return [path, { kind: "repl", from: body ? new Expression(body, rule.flags ?? "") : rule.pattern, to: rule.replacement ?? "" }];
      }
      return [path, { kind: isAdding ? "+=" : "=", value: parseJSON(value) }];
    } catch { return [path, { kind: "=", value }]; }
  }
  function parseSteps(text) {
    const steps = [];
    let index = text[0] === "$" ? 1 : 0;
    while (index < text.length) {
      let isDeep = false;
      if (text.startsWith("..", index)) { isDeep = true; index += 2; } else if (text[index] === ".") index++;
      if (index >= text.length) break;
      if (text[index] === "[") {
        const end = scan(text, index, (letter, depth) => letter === "]" && depth === 0), inner = text.slice(index + 1, end);
        index = end + 1;
        if (inner[0] === "?") { steps.push({ test: parseTest(inner.slice(1)) }); continue; }
        const names = inner === "*" ? null : inner.split(",").map((key) => key.trim().replace(/^["']|["']$/g, ""));
        steps.push({ isDeep, name: names?.length === 1 ? names[0] : undefined, matches: names ? (key) => names.includes(key) : () => true });
      } else if (text[index] === "/") {
        let end = index + 1;
        while (end < text.length && text[end] !== "/") end += text[end] === "\\" ? 2 : 1;
        const wanted = expression(text.slice(index, end + 1));
        index = end + 1;
        steps.push({ isDeep, matches: (key) => wanted.test(key) });
      } else {
        const name = /^[^.[]+/.exec(text.slice(index));
        if (!name) return null;
        index += name[0].length;
        steps.push(name[0] === "*" ? { isDeep, matches: () => true } : { isDeep, name: name[0], matches: (key) => key === name[0] });
      }
    }
    return steps;
  }
  function parseTest(text) {
    const negated = text[0] === "!", body = negated ? text.slice(1) : text;
    // `*` is also a step, so only `*=` counts as a comparison.
    let place;
    for (place = 0; place < body.length; place++) {
      const end = scan(body, place, (letter, depth) => depth === 0 && /[=<>!^$*]/.test(letter));
      place = end;
      if (end >= body.length || body[end] !== "*" || body[end + 1] === "=") break;
    }
    const found = /^(==|!=|\^=|\$=|\*=|>=|<=|>|<|=)(.*)$/s.exec(body.slice(place)), steps = parseSteps(found ? body.slice(0, place) : body);
    let wanted;
    if (found) {
      const value = found[2].trim().replace(/^'(.*)'$/s, (_, inner) => writeJSON(inner));
      if (/^\/.+\/[a-z]*$/s.test(value)) wanted = expression(value);
      else try { wanted = parseJSON(value); } catch { wanted = value; }
    }
    const compare = {
      "=": (a) => (wanted instanceof RegExp ? wanted.test(String(a)) : a === wanted), "==": (a) => a === wanted, "!=": (a) => a !== wanted, "^=": (a) => String(a).startsWith(wanted), "$=": (a) => String(a).endsWith(wanted),
      "*=": (a) => String(a).includes(wanted), ">": (a) => a > wanted, "<": (a) => a < wanted, ">=": (a) => a >= wanted, "<=": (a) => a <= wanted,
    };
    return (value) => {
      if (!steps) return false;
      return follow([[{ value }, "value"]], steps).some(([owner, key]) => (found ? compare[found[1]](owner[key]) : true)) !== negated;
    };
  }
  function follow(places, steps, createsLast = false) {
    steps.forEach((step, position) => {
      if (step.test) { places = places.filter(([owner, key]) => step.test(owner[key])); return; }
      const next = [];
      const look = (value, depth) => {
        if (value === null || typeof value !== "object" || depth > 80) return;
        for (const key of Object.keys(value)) {
          if (step.matches(key)) next.push([value, key]);
          if (step.isDeep) look(value[key], depth + 1);
        }
      };
      for (const [owner, key] of places) {
        const value = owner[key];
        // Setting a switch that the page left out has to work too.
        if (createsLast && position === steps.length - 1 && step.name && !step.isDeep && value && typeof value === "object" && !Array.isArray(value)) next.push([value, step.name]);
        else look(value, 0);
      }
      places = next;
    });
    return places;
  }

  /// `/from/to/` or `/from/` with a replacement of its own.
  function replacer(pattern, replacement = "") {
    if (pattern === "" ) return () => replacement;
    if (pattern === "*") return () => replacement;
    const wanted = pattern[0] === "/" ? expression(pattern) : pattern;
    return (text) => text.replace(wanted, replacement);
  }

  // ---- Requests

  /// `url:/x/ method:POST` or simply a pattern for the address.
  function requestMatcher(text = "") {
    const tests = [];
    for (const part of text.split(/\s+(?=[a-zA-Z]+[:=])|\s+(?![^/]*\/[gimsuy]*$)/).filter(Boolean)) {
      const found = /^([a-zA-Z]+)[:=](.+)$/.exec(part);
      const isName = found && !/^https?$/.test(found[1]);
      tests.push([isName ? found[1] : "url", matcher(isName ? found[2] : part)]);
    }
    return (details) => tests.every(([name, test]) => test(details[name] ?? (name === "request" ? details.url : "")));
  }
  function describeFetch(args) {
    const [target, init] = args, isRequest = target instanceof Request;
    const read = (key) => init?.[key] ?? (isRequest ? target[key] : undefined);
    return { url: isRequest ? target.url : String(target), method: read("method") ?? "GET", mode: read("mode"), body: typeof init?.body === "string" ? init.body : "", credentials: read("credentials") };
  }
  function answer(text = "") {
    if (text === "" || text === "emptyStr") return "";
    if (text === "true" || text === "false") return text;
    if (text === "emptyObj" || text === "{}") return "{}";
    if (text === "emptyArr" || text === "[]") return "[]";
    const size = /^length:(\d+)(?:-(\d+))?$/.exec(text);
    if (size) {
      const low = Number(size[1]), high = Number(size[2] ?? size[1]), length = Math.min(low + Math.floor(Math.random() * (high - low + 1)), 500_000);
      return Array.from({ length }, () => " abcdefghijklmnopqrstuvwxyz"[Math.floor(Math.random() * 27)]).join("");
    }
    return text;
  }
  function preventFetch(needle, body, extra) {
    const matches = requestMatcher(needle);
    let meta = {};
    try { if (extra?.[0] === "{") meta = parseJSON(extra); } catch {}
    wrap("fetch", (target, self, args) => {
      const details = describeFetch(args);
      if (needle === "" || !matches(details)) return reflect.apply(target, self, args);
      const response = new Response(answer(body), { status: 200, statusText: "OK", headers: meta.headers ?? { "Content-Type": "text/plain" } });
      define(response, "url", { value: new URL(details.url, page.location.href).href });
      define(response, "type", { value: extra === "opaque" ? "opaque" : meta.type ?? "basic" });
      return Promise.resolve(response);
    });
  }
  function editFetch(edit, needle) {
    const matches = requestMatcher(needle);
    wrap("fetch", (target, self, args) => {
      const reply = reflect.apply(target, self, args);
      if (!matches(describeFetch(args))) return reply;
      return reply.then(async (response) => {
        try {
          const old = await response.clone().text(), text = edit(old);
          if (text === old) return response;
          const changed = new Response(text, { status: response.status, statusText: response.statusText, headers: response.headers });
          for (const key of ["url", "type", "ok", "redirected"]) define(changed, key, { value: response[key] });
          return changed;
        } catch { return response; }
      });
    });
  }
  function subclassXHR(make) {
    const Base = page.XMLHttpRequest, Changed = make(Base);
    define(Changed, "name", { value: "XMLHttpRequest" });
    Changed.toString = toText.bind(NativeXHR);
    define(Changed.prototype, Symbol.toStringTag, { configurable: true, value: "XMLHttpRequest" });
    page.XMLHttpRequest = Changed;
  }
  function preventXHR(needle, body, trusted) {
    const matches = requestMatcher(needle);
    subclassXHR((Base) => class extends Base {
      #details = null;
      #isFake = false;
      open(method, url, ...rest) {
        this.#details = { method, url: new URL(url, page.location.href).href };
        this.#isFake = needle !== "" && matches(this.#details);
        return super.open(method, url, ...rest);
      }
      send(data) {
        if (!this.#isFake) return super.send(data);
        const text = answer(body);
        let value = text;
        if (this.responseType === "json") try { value = parseJSON(text); } catch { value = {}; }
        else if (this.responseType === "arraybuffer") value = new TextEncoder().encode(text).buffer;
        else if (this.responseType === "blob") value = new Blob([text]);
        else if (this.responseType === "document") value = new DOMParser().parseFromString(text || "<html></html>", "text/html");
        const isText = this.responseType === "" || this.responseType === "text", url = this.#details.url;
        const facts = { readyState: 4, status: 200, statusText: "OK", response: value, responseURL: url, responseText: isText ? text : "", responseXML: null };
        for (const [key, fact] of Object.entries(facts)) define(this, key, { configurable: true, get: () => fact });
        later(() => {
          this.dispatchEvent(new Event("readystatechange"));
          this.dispatchEvent(new ProgressEvent("load"));
          this.dispatchEvent(new ProgressEvent("loadend"));
        }, 1);
      }
      getResponseHeader(name) { return this.#isFake ? (/^content-type$/i.test(name) ? "text/plain" : null) : super.getResponseHeader(name); }
      getAllResponseHeaders() { return this.#isFake ? "content-type: text/plain\r\n" : super.getAllResponseHeaders(); }
    });
  }
  function editXHR(edit, needle) {
    const matches = requestMatcher(needle);
    subclassXHR((Base) => class extends Base {
      #isWatched = false;
      #cache = null;
      open(method, url, ...rest) {
        this.#cache = null;
        try { this.#isWatched = matches({ method, url: new URL(url, page.location.href).href }); } catch {}
        return super.open(method, url, ...rest);
      }
      get response() {
        const value = super.response;
        if (!this.#isWatched || this.readyState !== 4 || value === null) return value;
        if (this.#cache?.from === value) return this.#cache.to;
        let to = value;
        try {
          if (typeof value === "string") to = edit(value);
          else if (this.responseType === "json") to = parseJSON(edit(writeJSON(value)));
        } catch {}
        this.#cache = { from: value, to };
        return to;
      }
      get responseText() {
        if (!this.#isWatched || this.readyState !== 4) return super.responseText;
        const value = this.response;
        return typeof value === "string" ? value : super.responseText;
      }
    });
  }
  const asText = (edit) => (text) => {
    let data;
    try { data = parseJSON(text); } catch { return text; }
    const before = writeJSON(data);
    edit(data);
    const after = writeJSON(data);
    return after === before ? text : after;
  };
  const asLines = (edit) => (text) => text.split(/(\r?\n)+/).map((line) => (line.trim() ? asText(edit)(line) : line)).join("");

  // ---- Page storage

  function writeCookie(name, value, { path = "/", age = 0, domain = "" } = {}) {
    if (path === "none") path = "";
    let text = `${/[^\w!#$%&'*+.^`|~-]/.test(name) ? encodeURIComponent(name) : name}=${value}`;
    if (age) text += `; expires=${new Date(Date.now() + age * 1000).toUTCString()}`;
    if (path) text += `; path=${path}`;
    if (domain) text += `; domain=${domain}`;
    if (page.location.protocol === "https:") text += "; Secure";
    document.cookie = text;
  }
  const readCookie = (name) => document.cookie.split(/;\s*/).map((part) => part.split("=")).find(([key]) => key === name)?.slice(1).join("=");
  function setCookie(name, value, path, trusted, age = 0) {
    if (!name || (!trusted && !isPlainValue(value))) return false;
    const filled = fill(value);
    if (readCookie(name) === filled) return false;
    writeCookie(name, filled, { path: path || "/", age });
    return readCookie(name) !== undefined;
  }
  function setStorage(store, name, value, trusted) {
    if (!name || (!trusted && !isPlainValue(value))) return;
    try {
      if (value === "$remove$") {
        const test = matcher(name[0] === "/" ? name : `/^${escape(name)}$/`);
        for (const key of Object.keys(store)) if (test(key)) store.removeItem(key);
      } else store.setItem(name, value === '""' || value === "''" ? "" : fill(value));
    } catch {}
  }

  // ---- Shared by several fixes

  function setConstant(trusted, chain, text, ...rest) {
    const found = constant(text ?? "", trusted);
    if (!chain || !found) return;
    const extra = options(rest, 0), kind = ["asFunction", "asCallback", "asResolved", "asRejected"].find((name) => rest.includes(name));
    let { value } = found;
    const inner = value;
    if (kind === "asFunction") value = () => inner;
    if (kind === "asCallback") value = () => () => inner;
    if (kind === "asResolved") value = Promise.resolve(inner);
    if (kind === "asRejected") value = Promise.reject(inner);
    if (typeof value === "function") try { define(value, "name", { value: chain.split(".").pop() }); } catch {}
    const install = () => watch(chain, (owner, name, old) => {
      // A value of another kind would break the page more often than it would help.
      const current = old?.get ? undefined : old?.value;
      if (!trusted && !kind && current !== undefined && current !== null && value !== undefined && value !== null && typeof current !== typeof value) return null;
      return { get: () => value, set: nothing };
    });
    const when = extra.runAt ?? rest.find((word) => ["interactive", "complete", "end", "idle", "2", "3"].includes(word));
    when ? onReady(install, when) : install();
  }
  function abortOnRead(chain) {
    if (chain) watch(chain, () => ({ get: stop, set: nothing }));
  }
  function abortOnWrite(chain) {
    if (chain) watch(chain, (owner, name, old) => { delete owner[name]; return { get: () => old?.value, set: stop }; });
  }
  function abortCurrentScript(chain, needle = "", context = "") {
    if (!chain) return;
    const text = matcher(needle), from = matcher(context), ours = document.currentScript;
    const check = () => {
      const script = document.currentScript;
      if (!script || script === ours || !(script instanceof HTMLScriptElement)) return;
      if (context !== "" && !from(script.src)) return;
      let body = script.textContent;
      if (body.trim() === "" && script.src.startsWith("data:")) try { body = decodeURIComponent(script.src.split(",").slice(1).join(",")); } catch {}
      if (text(body)) stop();
    };
    watch(chain, (owner, name, old) => {
      let value = old && "value" in old ? old.value : undefined;
      if (!old && name in owner) try { value = owner[name]; } catch {}
      return {
        get() { check(); return old?.get ? old.get.call(this) : value; },
        set(next) { check(); old?.set ? old.set.call(this, next) : (value = next); },
      };
    });
  }
  function preventTimer(kind, needle = "", delay) {
    if (needle === "" && !delay) return;
    const text = matcher(needle), time = delayMatcher(delay);
    wrap(kind, (target, self, args) => {
      if (text(source(args[0])) && time(args[1])) args[0] = nothing;
      return reflect.apply(target, self, args);
    });
  }
  function adjustTimer(kind, needle = "", delay = "1000", boost = "0.05") {
    const text = matcher(needle), isAny = delay === "*", wanted = Number(delay || 1000), factor = Math.min(Math.max(Number(boost) || 0.05, 0.001), 50);
    wrap(kind, (target, self, args) => {
      if ((isAny || Number(args[1]) === wanted) && text(source(args[0]))) args[1] = Number(args[1] || 0) * factor;
      return reflect.apply(target, self, args);
    });
  }
  /// Changes or empties scripts and other nodes as the page adds them, before they run.
  function editNodes(kind, change) {
    const isKind = matcher(kind[0] === "/" ? kind : `/^${escape(kind)}$/i`);
    const visit = (node) => {
      if (!isKind(node.nodeName)) return;
      if (node === document.currentScript) return;
      const old = node.textContent, text = change(old);
      if (text === null || text === old) return;
      if (page.trustedTypes?.createPolicy && node.nodeName === "SCRIPT") try { node.textContent = page.trustedTypes.createPolicy(token, { createScript: (value) => value }).createScript(text); return; } catch {}
      node.textContent = text;
    };
    const observer = new MutationObserver((records) => { for (const record of records) for (const node of record.addedNodes) visit(node); });
    observer.observe(document, { childList: true, subtree: true });
    for (const node of document.querySelectorAll("*")) visit(node);
    // Lists aim at scripts in the page itself, so there is no need to watch forever.
    onReady(() => later(() => observer.disconnect(), 10_000), "complete");
  }
  function removeText(kind, needle = "", ...rest) {
    if (!kind || !needle) return;
    const text = matcher(needle), extra = options(rest, 0), also = extra.condition ? matcher(extra.condition) : () => true;
    editNodes(kind, (value) => (text(value) && also(value) ? "" : null));
  }
  function replaceText(kind, pattern = "", replacement = "", ...rest) {
    if (!kind || !pattern) return;
    const change = replacer(pattern, fill(replacement)), extra = options(rest, 0), also = matcher(extra.condition ?? "");
    editNodes(kind, (value) => (also(value) ? change(value) : null));
  }
  function decoyWindow() {
    const frame = { closed: false, opener: page, close() { this.closed = true; }, focus: nothing, blur: nothing, postMessage: nothing, moveTo: nothing, resizeTo: nothing, document: document.implementation.createHTMLDocument(""), location: { href: "about:blank", assign: nothing, replace: nothing, reload: nothing } };
    return new Proxy(frame, { get: (target, key) => (key in target ? target[key] : undefined), set: () => true });
  }
  function preventOpen(pattern = "", delay = "") {
    let needle = pattern;
    if (needle === "0") needle = "!"; // An old way to write "nothing but".
    if (needle === "1") needle = "";
    const matches = matcher(needle);
    wrap("open", (target, self, args) => {
      if (!matches(args[0] ?? "")) return reflect.apply(target, self, args);
      const decoy = decoyWindow();
      if (delay && !Number.isNaN(Number(delay))) later(() => { decoy.closed = true; }, Number(delay) * 1000);
      return decoy;
    });
  }
  function preventListener(type = "", needle = "", ...rest) {
    const kind = matcher(type), text = matcher(needle), { elements } = options(rest, 0);
    if (type === "" && needle === "") return;
    const isTarget = (self) => {
      if (!elements) return true;
      if (elements === "window") return self === page;
      if (elements === "document") return self === document;
      try { return self instanceof Element && self.matches(elements); } catch { return false; }
    };
    wrap("EventTarget.prototype.addEventListener", (target, self, args) => {
      const [name, listener] = args;
      const body = typeof listener === "object" && listener ? source(listener.handleEvent) : source(listener);
      if (kind(name) && text(body) && isTarget(self ?? page)) return undefined;
      return reflect.apply(target, self, args);
    });
  }
  function clickInTurn(selectors = "", needed = "", delay = "") {
    for (const part of needed.split(/\s*,\s*/).filter(Boolean)) {
      const isMissing = part[0] === "!", [place, key] = part.replace(/^!/, "").split(/:(.+)/);
      const text = place === "cookie" ? document.cookie : (() => { try { return Object.keys(page[place === "sessionStorage" ? "sessionStorage" : "localStorage"]).join(";"); } catch { return ""; } })();
      if (matcher(key ?? "")(text) === isMissing) return;
    }
    const steps = selectors.split(/\s*,\s*(?![^([]*[)\]])/).filter(Boolean);
    let limit = 11_000;
    if (steps.length > 1 && /^\d+$/.test(steps.at(-1))) limit = Number(steps.pop());
    const deadline = Date.now() + limit + Number(delay || 0);
    const find = (selector) => {
      let root = document;
      const parts = selector.split(" >>> ");
      for (const part of parts.slice(0, -1)) { root = root.querySelector(part)?.shadowRoot; if (!root) return null; }
      try { return root.querySelector(parts.at(-1)); } catch { return null; }
    };
    const next = () => {
      if (steps.length === 0 || Date.now() > deadline) return;
      if (/^\d+$/.test(steps[0])) return void later(next, Number(steps.shift()));
      const element = find(steps[0]);
      if (element) { element.click(); steps.shift(); return void later(next, 100); }
      later(next, 120);
    };
    onReady(() => later(next, Number(delay || 0) || 1));
  }
  function replaceArgument(chain, position, text = "", ...rest) {
    const extra = options(rest, 0), also = matcher(extra.condition ?? ""), index = Number(position);
    const repl = /^repl:\/(.+?)(?<!\\)\/(.*)\/([gimsuy]*)$/s.exec(text);
    const change = (value) => {
      if (repl) return typeof value === "string" ? value.replace(new Expression(repl[1], repl[3]), repl[2]) : value;
      if (text.startsWith("json:")) try { return parseJSON(text.slice(5)); } catch { return value; }
      if (text.startsWith("add:")) return Number(value) + Number(text.slice(4));
      return constant(text, true).value;
    };
    const edit = (args) => {
      const place = index < 0 ? args.length + index : index;
      if (also(typeof args[place] === "object" ? safeText(args[place]) : source(args[place]))) args[place] = change(args[place]);
      return args;
    };
    if (!chain) return;
    const install = () => wrap(chain, (target, self, args) => reflect.apply(target, self, edit([...args])), (target, args, type) => reflect.construct(target, edit([...args]), type));
    resolve(chain)?.value ? install() : onReady(install);
  }
  const safeText = (value) => { try { return writeJSON(value) ?? ""; } catch { return ""; } };
  function onAttributes(run, when = "") {
    const isStaying = /stay/.test(when), start = /complete/.test(when) ? "complete" : /asap/.test(when) ? "loading" : "interactive";
    onReady(() => { run(); if (isStaying || !when) onChanges(run, true); }, start);
  }

  // ---- Stand-ins for blocked files

  // Some pages stop working, or complain, when an ad or statistics file is missing. These answer in its place and do nothing.
  const silence = "data:audio/wav;base64,UklGRiwAAABXQVZFZm10IBAAAAABAAEAQB8AAIA+AAACABAAZGF0YQgAAAAAAAAAAAAAAA==";
  const noVideoAds = '<VAST version="4.0"></VAST>', noAdBreaks = '<vmap:VMAP xmlns:vmap="http://www.iab.net/videosuite/vmap" version="1.0"></vmap:VMAP>';
  /// Defines a global only if the page has none, so real code always wins.
  const provide = (name, value) => { if (page[name] === undefined || page[name] === null) try { page[name] = value; } catch {} };
  const call = (run, ...args) => { if (typeof run === "function") later(() => { try { run(...args); } catch (error) { console.error(error); } }, 1); };
  /// An object on which every method exists and returns the object itself.
  function chainable(known = {}) {
    const self = new Proxy(function () {}, {
      get: (_, key) => (key in known ? known[key] : key === Symbol.toPrimitive ? () => "" : key === "then" || typeof key === "symbol" ? undefined : () => self),
      set: (_, key, value) => { known[key] = value; return true; },
      apply: () => self,
    });
    return self;
  }
  const standIns = {
    analytics() {
      const tracker = chainable({ get: () => "", send: nothing });
      const ga = function (...args) {
        const last = args.at(-1);
        if (typeof last === "function") return call(last, tracker);
        if (last && typeof last === "object") call(last.hitCallback);
      };
      Object.assign(ga, { create: () => tracker, getByName: () => tracker, getAll: () => [tracker], remove: nothing, loaded: true });
      const name = typeof page.GoogleAnalyticsObject === "string" ? page.GoogleAnalyticsObject : "ga", waiting = page[name]?.q;
      page[name] = ga;
      if (Array.isArray(waiting)) for (const args of waiting) ga(...args);
      page._gaq = { push: (...items) => { for (const item of items) if (typeof item === "function") call(item); } };
      provide("_gat", chainable());
    },
    tagManager() {
      const layer = (page.dataLayer ??= []);
      if (typeof layer.push !== "function" || layer.pontil) return;
      const answer = (item) => { if (item && typeof item === "object") { call(item.eventCallback); const last = item[2]; if (last && typeof last === "object") { call(last.event_callback); if (item[0] === "get") call(item[3], ""); } } };
      const push = layer.push.bind(layer);
      layer.push = (...items) => { items.forEach(answer); return push(...items); };
      layer.pontil = true;
      layer.forEach(answer);
      provide("google_tag_manager", {});
    },
    adsense() {
      page.adsbygoogle = { loaded: true, length: 0, push: nothing };
      onReady(() => { for (const slot of all(".adsbygoogle")) { slot.dataset.adsbygoogleStatus = "done"; slot.dataset.adStatus = "unfilled"; } });
    },
    publisherTag() {
      const listeners = new Map();
      const service = chainable({
        addEventListener(name, run) { listeners.set(name, [...(listeners.get(name) ?? []), run]); return service; },
        getSlots: () => [...slots.values()], getTargeting: () => [], getTargetingKeys: () => [], isInitialLoadDisabled: () => false, enableServices: nothing, refresh: nothing,
      });
      const slots = new Map();
      const slot = (path, size, id) => {
        const made = chainable({ getAdUnitPath: () => path, getSlotElementId: () => id ?? "", getTargeting: () => [], getTargetingKeys: () => [], getSizes: () => [], getResponseInformation: () => null, getHtml: () => "", getOutOfPage: () => false });
        slots.set(id, made);
        return made;
      };
      const display = (id) => {
        const target = typeof id === "string" ? id : id?.getSlotElementId?.() ?? id?.id, found = slots.get(target);
        for (const name of ["slotRequested", "slotResponseReceived", "slotRenderEnded"]) for (const run of listeners.get(name) ?? []) call(run, { slot: found, isEmpty: true, size: null, serviceName: "publisher_ads" });
      };
      const waiting = page.googletag?.cmd ?? [];
      const tag = chainable({
        apiReady: true, pubadsReady: true, pubads: () => service, companionAds: () => service, content: () => service, defineSlot: slot, defineOutOfPageSlot: (path, id) => slot(path, [], id),
        display, enableServices: nothing, destroySlots: () => true, getVersion: () => "1", sizeMapping: () => chainable({ build: () => [] }), setConfig: nothing, getConfig: () => ({}),
        enums: { OutOfPageFormat: {}, TrafficSource: {} }, cmd: { push: (...items) => { items.forEach((item) => call(item)); return items.length; } },
      });
      page.googletag = tag;
      if (Array.isArray(waiting)) waiting.forEach((item) => call(item));
    },
    amazon() {
      page.apstag = { init: (_, run) => call(run), fetchBids: (_, run) => call(run, []), setDisplayBids: nothing, targetingKeys: () => [], renderImp: nothing, _Q: [] };
    },
    prebid() {
      provide("canRunAds", true);
      provide("isAdBlockActive", false);
      const que = { push: (item) => call(item) }, waiting = page.pbjs?.que ?? [];
      page.pbjs ??= chainable({ requestBids: (request) => call(request?.bidsBackHandler, {}, false), getAdserverTargeting: () => ({}), getBidResponses: () => ({}), que, cmd: que });
      if (Array.isArray(waiting)) waiting.forEach((item) => call(item));
    },
    beacon() { page.COMSCORE = { purge: () => { page._comscore = []; }, beacon: nothing }; },
    recommendations() { page.OBR = chainable({ extern: chainable() }); },
    optimizely() { page.optimizely = { push: nothing, get: () => undefined }; },
    sensors() { page.sensorsDataAnalytic201505 = chainable({ init: nothing, quick: () => "", track: nothing }); },
    fingerprint() {
      const id = "00000000000000000000000000000000";
      const Print = function () {};
      Print.get = (settings, run) => call(run ?? settings, []);
      Print.getPromise = () => Promise.resolve([]);
      Print.x64hash128 = () => id;
      Print.prototype.get = (settings, run) => call(run ?? settings, id, []);
      page.Fingerprint2 = page.Fingerprint = Print;
    },
    /// Google's video ad kit. Players wait for it before they start, so it reports that there is nothing to show.
    videoAds() {
      const Emitter = class {
        #heard = new Map();
        addEventListener(types, run, _, scope) { for (const type of [].concat(types)) this.#heard.set(type, [...(this.#heard.get(type) ?? []), [run, scope]]); }
        removeEventListener(types, run) { for (const type of [].concat(types)) this.#heard.set(type, (this.#heard.get(type) ?? []).filter(([other]) => other !== run)); }
        emit(event) { for (const [run, scope] of this.#heard.get(event.type) ?? []) try { typeof run === "function" ? run.call(scope ?? this, event) : run?.handleEvent?.(event); } catch (error) { console.error(error); } }
      };
      const same = (...names) => Object.fromEntries(names.map((name) => [name, name.replace(/_([a-z])/gi, (_, letter) => letter.toUpperCase())]));
      const EventTypes = {
        AD_BREAK_READY: "adBreakReady", AD_BUFFERING: "adBuffering", AD_CAN_PLAY: "adCanPlay", AD_METADATA: "adMetadata", AD_PROGRESS: "adProgress", ALL_ADS_COMPLETED: "allAdsCompleted", CLICK: "click", COMPLETE: "complete",
        CONTENT_PAUSE_REQUESTED: "contentPauseRequested", CONTENT_RESUME_REQUESTED: "contentResumeRequested", DURATION_CHANGE: "durationChange", EXPANDED_CHANGED: "expandedChanged", FIRST_QUARTILE: "firstQuartile", IMPRESSION: "impression",
        INTERACTION: "interaction", LINEAR_CHANGED: "linearChanged", LOADED: "loaded", LOG: "log", MIDPOINT: "midpoint", PAUSED: "pause", RESUMED: "resume", SKIPPABLE_STATE_CHANGED: "skippableStateChanged", SKIPPED: "skip", STARTED: "start",
        THIRD_QUARTILE: "thirdQuartile", USER_CLOSE: "userClose", VIDEO_CLICKED: "videoClicked", VIDEO_ICON_CLICKED: "videoIconClicked", VIEWABLE_IMPRESSION: "viewable_impression", VOLUME_CHANGED: "volumeChange", VOLUME_MUTED: "mute",
      };
      class AdEvent { static Type = EventTypes; constructor(type) { this.type = type; } getAd() { return ad; } getAdData() { return {}; } preventDefault() {} stopPropagation() {} }
      class AdError extends Error {
        static ErrorCode = { ADS_REQUEST_NETWORK_ERROR: 1012, FAILED_TO_REQUEST_ADS: 1005, UNKNOWN_AD_RESPONSE: 1010, VAST_EMPTY_RESPONSE: 1009, VIDEO_PLAY_ERROR: 400 };
        static Type = { AD_LOAD: "adLoadError", AD_PLAY: "adPlayError" };
        constructor(type = "adLoadError", code = 1009, _, message = "The VAST response document is empty.") { super(message); this.type = type; this.code = code; }
        getErrorCode() { return this.code; } getType() { return this.type; } getMessage() { return this.message; } getVastErrorCode() { return 303; } getInnerError() { return null; } toString() { return `AdError ${this.code}: ${this.message}`; }
      }
      class AdErrorEvent { static Type = { AD_ERROR: "adError" }; type = "adError"; constructor(error) { this.error = error; } getError() { return this.error ?? new AdError(); } getUserRequestContext() { return {}; } }
      class AdsManagerLoadedEvent { static Type = { ADS_MANAGER_LOADED: "adsManagerLoaded" }; type = "adsManagerLoaded"; constructor(context) { this.context = context; } getAdsManager() { return new AdsManager(); } getUserRequestContext() { return this.context; } }
      const ad = chainable({
        getAdId: () => "", getAdPodInfo: () => ({ getAdPosition: () => 1, getIsBumper: () => false, getMaxDuration: () => -1, getPodIndex: () => 0, getTimeOffset: () => 0, getTotalAds: () => 1 }), getAdSystem: () => "", getCompanionAds: () => [], getDuration: () => 0,
        getHeight: () => 0, getWidth: () => 0, getMediaUrl: () => null, getTitle: () => "", getWrapperAdIds: () => [], getWrapperAdSystems: () => [], isLinear: () => true, isSkippable: () => true, getUniversalAdIds: () => [], getSkipTimeOffset: () => -1,
      });
      class AdsManager extends Emitter {
        #volume = 1;
        #isDone = false;
        collapse() {} configureAdsManager() {} destroy() { this.#isDone = true; } discardAdBreak() {} expand() {} focus() {} pause() {} resume() {} resize() {} skip() {} updateAdsRenderingSettings() {}
        getAdSkippableState() { return false; } getCuePoints() { return []; } getCurrentAd() { return ad; } getRemainingTime() { return 0; } isCustomClickTrackingUsed() { return false; } isCustomPlaybackUsed() { return false; }
        getVolume() { return this.#volume; } setVolume(value) { this.#volume = value; } stop() {}
        init() { if (!this.#isDone) later(() => this.emit(new AdEvent(EventTypes.LOADED)), 1); }
        start() {
          const { AD_BUFFERING: buffering, STARTED: started, IMPRESSION: impression, COMPLETE: complete, ALL_ADS_COMPLETED: all, CONTENT_PAUSE_REQUESTED: pause, CONTENT_RESUME_REQUESTED: resume } = EventTypes;
          later(() => { for (const type of [pause, buffering, started, impression, complete, all, resume]) if (!this.#isDone) this.emit(new AdEvent(type)); }, 1);
        }
      }
      class AdsLoader extends Emitter {
        #settings = new ImaSdkSettings();
        contentComplete() {} destroy() {} getSettings() { return this.#settings; } getVersion() { return "3.600.0"; }
        requestAds(_, context) { later(() => this.emit(new AdsManagerLoadedEvent(context)), 1); }
      }
      class ImaSdkSettings {
        #kept = {};
        static CompanionBackfillMode = { ALWAYS: "always", ON_MASTER_AD: "on_master_ad" };
        static VpaidMode = { DISABLED: 0, ENABLED: 1, INSECURE: 2 };
        getCompanionBackfill() { return "always"; } getDisableCustomPlaybackForIOS10Plus() { return false; } getDisabledFlashAds() { return true; } getFeatureFlags() { return {}; } getLocale() { return this.#kept.locale ?? "en"; } getNumRedirects() { return 4; }
        getPlayerType() { return this.#kept.type ?? ""; } getPlayerVersion() { return this.#kept.version ?? ""; } getPpid() { return ""; } getSessionId() { return ""; } getVpaidMode() { return 0; } isCookiesEnabled() { return true; } isVpaidAdapter() { return false; }
        setLocale(value) { this.#kept.locale = value; } setPlayerType(value) { this.#kept.type = value; } setPlayerVersion(value) { this.#kept.version = value; }
        setAutoPlayAdBreaks() {} setCompanionBackfill() {} setCookiesEnabled() {} setDisableCustomPlaybackForIOS10Plus() {} setDisableFlashAds() {} setFeatureFlags() {} setIsVpaidAdapter() {} setNumRedirects() {} setPpid() {} setSessionId() {} setVpaidAllowed() {} setVpaidMode() {}
      }
      class AdDisplayContainer { constructor(place) { if (place instanceof Element) place.append(document.createElement("div")); } destroy() {} initialize() {} }
      class AdsRequest { setAdWillAutoPlay() {} setAdWillPlayMuted() {} setContinuousPlayback() {} }
      const plain = () => class {}, ima = {
        AdCuePoints: { PREROLL: 0, POSTROLL: -1 }, AdDisplayContainer, AdError, AdErrorEvent, AdEvent, AdPodInfo: plain(), AdProgressData: plain(), AdsLoader, AdsManager, AdsManagerLoadedEvent, AdsRenderingSettings: plain(), AdsRequest, ImaSdkSettings, settings: new ImaSdkSettings(),
        CompanionAdSelectionSettings: class { static CreativeType = { ALL: "All", FLASH: "Flash", IMAGE: "Image" }; static ResourceType = { ALL: "All", HTML: "Html", IFRAME: "IFrame", STATIC: "Static" }; static SizeCriteria = { IGNORE: "IgnoreSize", SELECT_EXACT_MATCH: "SelectExactMatch", SELECT_NEAR_MATCH: "SelectNearMatch", SELECT_FLUID: "SelectFluid" }; },
        UiElements: { AD_ATTRIBUTION: "adAttribution", COUNTDOWN: "countdown" }, OmidAccessMode: same("DOMAIN", "FULL", "LIMITED"), OmidVerificationVendor: { OTHER: 1 }, UniversalAdIdInfo: plain(), ViewMode: { FULLSCREEN: "fullscreen", NORMAL: "normal" }, VERSION: "3.600.0",
        dai: { api: chainable() },
      };
      page.google = page.google ?? {};
      if (!page.google.ima?.AdsLoader) page.google.ima = ima;
    },
  };
  const standInNames = [
    [/google-analytics|analytics\.js|ga\.js/, "analytics"], [/gtm\.js|gtag|googletagmanager/, "tagManager"], [/adsbygoogle/, "adsense"], [/gpt/, "publisherTag"], [/apstag|amazon_ads/, "amazon"], [/prebid/, "prebid"],
    [/beacon/, "beacon"], [/outbrain/, "recommendations"], [/optimizely/, "optimizely"], [/sensors/, "sensors"], [/fingerprint/, "fingerprint"], [/google-ima/, "videoAds"],
  ];
  /// Files that many sites depend on. The rest come from the lists, for the sites that need them.
  const commonFiles = [
    [/^https?:\/\/(www\.|ssl\.)?google-analytics\.com\/(analytics|ga)\.js/, "google-analytics"], [/^https?:\/\/www\.googletagmanager\.com\/(gtm|gtag\/js)/, "gtm.js"], [/^https?:\/\/pagead2\.googlesyndication\.com\/pagead\/js\/adsbygoogle\.js/, "adsbygoogle"],
    [/^https?:\/\/(www\.googletagservices|securepubads\.g\.doubleclick|pagead2\.googlesyndication)\.(com|net)\/tag\/js\/gpt\.js/, "gpt"], [/^https?:\/\/c\.amazon-adsystem\.com\/aax2\/(apstag|amzn_ads)\.js/, "apstag"], [/^https?:\/\/(s?b)\.scorecardresearch\.com\/(beacon|cs)/, "beacon"],
    [/^https?:\/\/widgets\.outbrain\.com\/outbrain\.js/, "outbrain"], [/^https?:\/\/imasdk\.googleapis\.com\/js\/sdkloader\/ima3(_debug)?\.js/, "google-ima"],
  ];
  function run(name) {
    if (name === "fuckadblock.js-3.2.0") return fixes["prevent-fab"]();
    if (/^nobab|^bab-/.test(name)) return fixes["prevent-bab"]();
    if (/^popads/.test(name)) return fixes["popads-dummy"]();
    const found = standInNames.find(([test]) => test.test(name));
    if (found) try { standIns[found[1]](); } catch {}
  }
  /// When a blocked file reports an error, its stand-in runs and the page hears that the file arrived.
  function answerBlockedFiles(rules) {
    const answered = new WeakSet();
    page.addEventListener("error", (event) => {
      const node = event.target;
      if (!(node instanceof HTMLElement) || answered.has(node)) return;
      const source = node.currentSrc || node.src || node.href || node.data;
      if (!source) return;
      const kind = { SCRIPT: "script", IMG: "image", LINK: "style-sheet", IFRAME: "child-document", VIDEO: "media", AUDIO: "media", SOURCE: "media", OBJECT: "other" }[node.tagName];
      const rule = rules.find((rule) => (rule.types.length === 0 || rule.types.includes(kind)) && rule.address.test(source));
      if (!rule) return;
      answered.add(node);
      event.stopImmediatePropagation();
      if (kind === "script") run(rule.answer);
      if (kind === "media") {
        const player = node.closest("video, audio");
        if (player && player.src !== silence) { answered.delete(node); player.src = silence; player.load(); }
        return;
      }
      if (kind === "image" && !node.dataset.pontil) { node.dataset.pontil = "1"; node.src = "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"; return; }
      node.dispatchEvent(new Event("load"));
    }, true);
  }
  const bodies = [[/noopvmap|vmap/, noAdBreaks], [/noopvast|vast/, noVideoAds], [/html|frame/, "<!DOCTYPE html><html><head></head><body></body></html>"]];

  // ---- The fixes, by name

  const fixes = {
    // Pontil's own, for filters about requests that need help from inside the page.
    "pontil-common-stand-ins": () => answerBlockedFiles(commonFiles.map(([address, answer]) => ({ address, answer, types: ["script"] }))),
    "pontil-stand-ins": (text) => {
      const rules = [];
      for (const { address, types, answer } of parseJSON(text)) try { rules.push({ address: new Expression(address, "i"), types, answer }); } catch {}
      answerBlockedFiles(rules);
      for (const { address, types, answer } of rules) {
        if (types.length > 0 && !types.includes("fetch")) continue;
        const body = bodies.find(([test]) => test.test(answer))?.[1] ?? "", needle = `url:/${address.source}/i`;
        preventFetch(needle, body);
        preventXHR(needle, body);
      }
    },
    "pontil-policy": (policy) => {
      const add = () => {
        if (!document.head) return false;
        const tag = document.createElement("meta");
        tag.httpEquiv = "Content-Security-Policy";
        tag.content = policy;
        document.head.prepend(tag);
        tag.remove();
        return true;
      };
      if (add()) return;
      const observer = new MutationObserver(() => { if (add()) observer.disconnect(); });
      observer.observe(document, { childList: true, subtree: true });
    },
    "set-constant": (...args) => setConstant(false, ...args),
    "trusted-set-constant": (...args) => setConstant(true, ...args),
    "abort-on-property-read": abortOnRead,
    "abort-on-property-write": abortOnWrite,
    "abort-current-script": abortCurrentScript,
    "abort-on-stack-trace": (chain, needle) => watch(chain, (owner, name, old) => {
      let value = old && "value" in old ? old.value : owner[name];
      return { get() { if (stackMatches(needle)) stop(); return old?.get ? old.get.call(this) : value; }, set(next) { if (stackMatches(needle)) stop(); value = next; } };
    }),
    "prevent-addEventListener": preventListener,
    "prevent-setTimeout": (...args) => preventTimer("setTimeout", ...args),
    "prevent-setInterval": (...args) => preventTimer("setInterval", ...args),
    "prevent-requestAnimationFrame": (needle = "") => {
      const text = matcher(needle);
      wrap("requestAnimationFrame", (target, self, args) => { if (needle && text(source(args[0]))) args[0] = nothing; return reflect.apply(target, self, args); });
    },
    "adjust-setTimeout": (...args) => adjustTimer("setTimeout", ...args),
    "adjust-setInterval": (...args) => adjustTimer("setInterval", ...args),
    "prevent-fetch": preventFetch,
    "prevent-xhr": (needle = "", body = "") => preventXHR(needle, body),
    "prevent-window-open": preventOpen,
    "json-prune": (prune, needed, stack) => {
      const edit = pruner(prune, needed, stack);
      wrap("JSON.parse", (target, self, args) => edit(reflect.apply(target, self, args)));
      wrap("Response.prototype.json", (target, self, args) => reflect.apply(target, self, args).then(edit));
    },
    "json-prune-fetch-response": (prune, needed, ...rest) => editFetch(asText(pruner(prune, needed)), options(rest, 0).propsToMatch),
    "json-prune-xhr-response": (prune, needed, ...rest) => editXHR(asText(pruner(prune, needed)), options(rest, 0).propsToMatch),
    "json-edit": (query = "", ...rest) => {
      const edit = editor(query), also = matcher(rest[0] === "matches" ? rest[1] : "");
      wrap("JSON.parse", (target, self, args) => { const data = reflect.apply(target, self, args); if (also(args[0])) edit(data); return data; });
    },
    "json-edit-fetch-response": (query, ...rest) => editFetch(asText(editor(query)), options(rest, 0).propsToMatch),
    "json-edit-xhr-response": (query, ...rest) => editXHR(asText(editor(query)), options(rest, 0).propsToMatch),
    "json-edit-fetch-request": (query, ...rest) => {
      const edit = asText(editor(query)), matches = requestMatcher(options(rest, 0).propsToMatch);
      wrap("fetch", (target, self, args) => {
        if (matches(describeFetch(args)) && typeof args[1]?.body === "string") args = [args[0], { ...args[1], body: edit(args[1].body) }];
        return reflect.apply(target, self, args);
      });
    },
    "jsonl-edit-fetch-response": (query, ...rest) => editFetch(asLines(editor(query)), options(rest, 0).propsToMatch),
    "jsonl-edit-xhr-response": (query, ...rest) => editXHR(asLines(editor(query)), options(rest, 0).propsToMatch),
    "trusted-replace-fetch-response": (pattern = "", replacement = "", needle = "") => editFetch(replacer(pattern, replacement), needle),
    "trusted-replace-xhr-response": (pattern = "", replacement = "", needle = "") => editXHR(replacer(pattern, replacement), needle),
    "xml-prune": (selector, check = "", needle = "") => {
      const edit = (text) => {
        if (!/^\s*</.test(text)) return text;
        const xml = new DOMParser().parseFromString(text, "text/xml");
        if (xml.querySelector("parsererror") || (check && !xml.querySelector(check))) return text;
        const found = all(selector, xml);
        found.forEach((node) => node.remove());
        return found.length ? new XMLSerializer().serializeToString(xml) : text;
      };
      editFetch(edit, needle);
      editXHR(edit, needle);
    },
    "m3u-prune": (pattern = "", needle = "") => {
      const wanted = matcher(pattern);
      const edit = (text) => {
        if (!text.trimStart().startsWith("#EXTM3U")) return text;
        if (/^\/.*\/[a-z]*$/s.test(pattern) && expression(pattern).flags.includes("m")) return text.replace(expression(pattern), "");
        const lines = text.split(/\r?\n/), kept = [];
        for (let index = 0; index < lines.length; index++) {
          if (lines[index].startsWith("#EXTINF") && lines[index + 1] && wanted(lines[index + 1])) { index++; if (lines[index + 1]?.startsWith("#EXT-X-DISCONTINUITY")) index++; continue; }
          kept.push(lines[index]);
        }
        return kept.join("\n");
      };
      editFetch(edit, needle);
      editXHR(edit, needle);
    },
    "remove-node-text": removeText,
    "replace-node-text": replaceText,
    "remove-attr": (names = "", selector = "", when = "") => {
      const list = names.split(/\s*\|\s*/).filter(Boolean), wanted = selector || list.map((name) => `[${CSS.escape(name)}]`).join(",");
      if (list.length) onAttributes(() => { for (const node of all(wanted)) for (const name of list) node.removeAttribute(name); }, when);
    },
    "remove-class": (names = "", selector = "", when = "") => {
      const list = names.split(/\s*\|\s*/).filter(Boolean), wanted = selector || list.map((name) => `.${CSS.escape(name)}`).join(",");
      if (list.length) onAttributes(() => { for (const node of all(wanted)) node.classList.remove(...list); }, when);
    },
    "set-attr": (selector, name, value = "") => {
      if (!selector || !name) return;
      const copied = /^\[(.+)\]$/.exec(value);
      if (!copied && !isPlainValue(value)) return;
      onReady(() => onChanges(() => { for (const node of all(selector)) { const next = copied ? node.getAttribute(copied[1]) : value; if (next !== null && node.getAttribute(name) !== next) node.setAttribute(name, next); } }));
    },
    "trusted-set-attr": (selector, name, value = "") => {
      if (selector && name) onReady(() => onChanges(() => { for (const node of all(selector)) if (node.getAttribute(name) !== value) node.setAttribute(name, value); }));
    },
    "set-cookie": (name, value, path) => { setCookie(name, value ?? "", path, false); },
    "trusted-set-cookie": (name, value, age, path) => {
      const seconds = age === "1year" ? 31_536_000 : age === "1day" ? 86_400 : Number(age) || 0;
      setCookie(name, value ?? "", path, true, seconds);
    },
    "set-cookie-reload": (name, value, path) => { if (setCookie(name, value ?? "", path, false)) page.location.reload(); },
    "trusted-set-cookie-reload": (name, value, age, path) => { if (setCookie(name, value ?? "", path, true, Number(age) || 0)) page.location.reload(); },
    "remove-cookie": (needle = "", ...rest) => {
      const test = matcher(needle);
      const run = () => {
        for (const part of document.cookie.split(/;\s*/)) {
          const name = part.split("=")[0].trim();
          if (!name || !test(name)) continue;
          const hosts = ["", page.location.hostname, "." + page.location.hostname, "." + page.location.hostname.split(".").slice(-2).join(".")];
          for (const host of hosts) for (const path of ["", "; path=/"]) document.cookie = `${name}=; expires=Thu, 01 Jan 1970 00:00:00 GMT${host && "; domain=" + host}${path}`;
        }
      };
      run();
      page.addEventListener("beforeunload", run);
      const { when } = options(rest, 0);
      for (const type of (when ?? "").split(/\s+/).filter((name) => name === "scroll" || name === "keydown")) document.addEventListener(type, run, { passive: true });
    },
    "set-local-storage-item": (name, value) => setStorage(page.localStorage, name, value ?? "", false),
    "set-session-storage-item": (name, value) => setStorage(page.sessionStorage, name, value ?? "", false),
    "trusted-set-local-storage-item": (name, value) => setStorage(page.localStorage, name, value ?? "", true),
    "trusted-set-session-storage-item": (name, value) => setStorage(page.sessionStorage, name, value ?? "", true),
    "trusted-click-element": clickInTurn,
    "trusted-replace-argument": replaceArgument,
    "trusted-prevent-xhr": (needle = "", body = "") => preventXHR(needle, body),
    "trusted-suppress-native-method": (chain, signature = "", how = "", stack = "") => {
      const tests = signature.split(/\s*\|\s*/).map((part) => part.replace(/^"(.*)"$/s, "$1").replace(/^'(.*)'$/s, "$1")).map((part) => (part === "" ? null : matcher(part)));
      wrap(chain, (target, self, args) => {
        const isMatch = tests.every((test, index) => !test || (index < args.length && test(typeof args[index] === "object" ? safeText(args[index]) : source(args[index]))));
        if (!isMatch || !stackMatches(stack)) return reflect.apply(target, self, args);
        if (how === "abort") stop();
        if (how === "debug") return reflect.apply(target, self, args);
        return undefined;
      });
    },
    "trusted-override-element-method": (chain, selector = "", how = "") => wrap(chain, (target, self, args) => {
      let isMatch = selector === "";
      try { isMatch ||= self.closest(selector) !== null; } catch {}
      if (!isMatch) return reflect.apply(target, self, args);
      if (how === "abort") stop();
      if (how === "true" || how === "false" || how === "null") return parseJSON(how);
      return undefined;
    }),
    "trusted-prevent-dom-bypass": (chain, property = "") => wrap(chain, (target, self, args) => {
      const nodes = args.filter((node) => node instanceof HTMLElement);
      const result = reflect.apply(target, self, args);
      for (const node of nodes) {
        try {
          if (node.contentWindow && String(node.contentWindow) === "[object Window]" && /^(about:blank|)$/.test(node.contentWindow.location.href)) {
            if (property) { let from = page, to = node.contentWindow; const parts = property.split("."), name = parts.pop(); for (const part of parts) { from = from[part]; to = to[part]; } to[name] = from[name]; }
            else define(node, "contentWindow", { value: page });
          }
        } catch {}
      }
      return result;
    }),
    "trusted-create-html": (parent, html = "", duration = "") => {
      const content = new DOMParser().parseFromString(html, "text/html");
      const nodes = [...content.head.childNodes, ...content.body.childNodes].map((node) => document.adoptNode(node));
      onReady(() => {
        const place = document.querySelector(parent);
        if (!place) return;
        place.append(...nodes);
        if (Number(duration) > 0) later(() => nodes.forEach((node) => node.remove()), Number(duration));
      });
    },
    "trusted-json-edit": (...args) => fixes["json-edit"](...args),
    "trusted-json-edit-fetch-response": (...args) => fixes["json-edit-fetch-response"](...args),
    "trusted-json-edit-xhr-response": (...args) => fixes["json-edit-xhr-response"](...args),
    "trusted-json-edit-fetch-request": (...args) => fixes["json-edit-fetch-request"](...args),
    "trusted-jsonl-edit-fetch-response": (...args) => fixes["jsonl-edit-fetch-response"](...args),
    "trusted-jsonl-edit-xhr-response": (...args) => fixes["jsonl-edit-xhr-response"](...args),
    "trusted-edit-inbound-object": (chain, position, query) => {
      const edit = editor(query ?? "");
      wrap(chain, (target, self, args) => { edit(args[Number(position) < 0 ? args.length + Number(position) : Number(position)]); return reflect.apply(target, self, args); });
    },
    "edit-inbound-object": (...args) => fixes["trusted-edit-inbound-object"](...args),
    "trusted-edit-outbound-object": (chain, query) => {
      const edit = editor(query ?? "");
      wrap(chain, (target, self, args) => { const result = reflect.apply(target, self, args); if (result instanceof Promise) return result.then((value) => { edit(value); return value; }); edit(result); return result; });
    },
    "edit-outbound-object": (...args) => fixes["trusted-edit-outbound-object"](...args),
    "trusted-replace-outbound-text": (chain, pattern = "", replacement = "", ...rest) => {
      const change = replacer(pattern, replacement), extra = options(rest, 0), also = matcher(extra.condition ?? ""), isBase64 = extra.encoding === "base64";
      const edit = (value) => {
        if (typeof value !== "string") return value;
        try { const text = isBase64 ? atob(value) : value; if (!also(text)) return value; const next = change(text); return isBase64 ? btoa(next) : next; } catch { return value; }
      };
      wrap(chain, (target, self, args) => { const result = reflect.apply(target, self, args); return result instanceof Promise ? result.then(edit) : edit(result); });
    },
    "edit-object-on-setter": (chain, query = "") => {
      const edit = editor(query);
      const change = (value) => { edit(value); return value; };
      watch(chain, (owner, name, old) => { let value = change(old?.value); return { get: () => value, set(next) { value = change(next); } }; });
    },
    "href-sanitizer": (selector, from = "text") => {
      if (!selector) return;
      const steps = from.split(/\s+(?=[?-])/);
      const target = (link) => {
        let value = link.href;
        for (const step of steps) {
          if (step === "text") value = link.textContent.trim().replace(/^[^\x21-\x7e]+|[^\x21-\x7e]+$/g, "");
          else if (step[0] === "?") try { value = new URL(value).searchParams.get(step.slice(1)) ?? ""; } catch { return ""; }
          else if (/^\[.+\]$/.test(step)) value = link.getAttribute(step.slice(1, -1)) ?? "";
          else if (step === "-base64") try { value = atob(value.split("/").pop()); } catch { return ""; }
          else if (step === "-https") value = value.replace(/^http:/, "https:");
        }
        try { const url = new URL(value); return /^https?:$/.test(url.protocol) ? url.href : ""; } catch { return ""; }
      };
      onReady(() => onChanges(() => {
        for (const link of all(selector)) {
          if (!(link instanceof HTMLAnchorElement) || link.dataset.pontil) continue;
          const next = target(link);
          if (next && next !== link.href) { link.href = next; link.dataset.pontil = "1"; }
        }
      }));
    },
    "prevent-eval-if": (needle = "") => {
      const text = matcher(needle);
      wrap("eval", (target, self, args) => (needle && text(args[0]) ? undefined : reflect.apply(target, page, args)));
    },
    "noeval": () => { page.eval = nothing; },
    "prevent-innerHTML": (selector = "", needle = "") => {
      const text = matcher(needle), old = describe(Element.prototype, "innerHTML");
      define(Element.prototype, "innerHTML", { ...old, set(value) { let isMatch = selector === ""; try { isMatch ||= this.matches(selector); } catch {} if (!(isMatch && text(value))) old.set.call(this, value); } });
    },
    "prevent-refresh": (delay = "") => onReady(() => {
      const meta = document.querySelector('meta[http-equiv="refresh" i][content]');
      if (!meta) return;
      const seconds = delay === "" ? parseInt(meta.content, 10) || 0 : Number(delay);
      later(() => page.stop(), Math.max(seconds * 1000 - 200, 0));
      meta.remove();
    }),
    "disable-newtab-links": () => document.addEventListener("click", (event) => {
      const link = event.target?.closest?.('a[target="_blank"]');
      if (link) event.preventDefault();
    }, true),
    "window-name-defuser": () => { if (page === page.top) page.name = ""; },
    "no-webrtc": () => {
      const Fake = function () { return { close: nothing, createDataChannel: nothing, createOffer: nothing, setRemoteDescription: nothing, addEventListener: nothing, toString: () => "[object RTCPeerConnection]" }; };
      for (const name of ["RTCPeerConnection", "webkitRTCPeerConnection"]) if (page[name]) page[name] = Fake;
    },
    "spoof-css": (selector, ...pairs) => {
      const fake = {};
      for (let index = 0; index + 1 < pairs.length; index += 2) fake[pairs[index]] = pairs[index + 1];
      const isTarget = (node) => { try { return node.matches(selector); } catch { return false; } };
      const camel = (name) => name.replace(/-([a-z])/g, (_, letter) => letter.toUpperCase());
      wrap("getComputedStyle", (target, self, args) => {
        const style = reflect.apply(target, self, args);
        if (!isTarget(args[0])) return style;
        const value = (name) => fake[name] ?? Object.entries(fake).find(([key]) => camel(key) === name)?.[1];
        return new Proxy(style, { get: (object, key) => { if (key === "getPropertyValue") return (name) => value(name) ?? object.getPropertyValue(name); const found = value(key) ?? object[key]; return typeof found === "function" ? found.bind(object) : found; } });
      });
      wrap("Element.prototype.getBoundingClientRect", (target, self, args) => {
        const box = reflect.apply(target, self, args);
        if (!isTarget(self)) return box;
        return new DOMRect(box.x, box.y, Number(fake._rectw ?? parseFloat(fake.width)) || box.width, Number(fake._recth ?? parseFloat(fake.height)) || box.height);
      });
    },
    "prevent-bab": () => {
      preventTimer("setTimeout", String.raw`/\.bab_elementid.$/`);
      wrap("eval", (target, self, args) => {
        const text = String(args[0]), marks = [/PoWEr\s*By\s*adBLOcK/i, /blockadblock/i, /babasbm/, /getItem\('babn'\)/, /bab_elementid/, /trap\(\)|fuckadb/i];
        if (marks.filter((mark) => mark.test(text)).length >= 2) { document.body?.style.removeProperty("visibility"); document.getElementById("babasbmsgx")?.remove(); return undefined; }
        return reflect.apply(target, page, args);
      });
    },
    "prevent-fab": () => {
      const Fake = function () {}, chain = function () { return this; };
      for (const name of ["check", "clearEvent", "emitEvent", "setOption"]) Fake.prototype[name] = chain;
      Fake.prototype.on = function (detected, run) { if (!detected && typeof run === "function") later(run, 1); return this; };
      Fake.prototype.onDetected = chain;
      Fake.prototype.onNotDetected = function (run) { if (typeof run === "function") later(run, 1); return this; };
      const ready = new Fake();
      for (const name of ["FuckAdBlock", "BlockAdBlock", "SniffAdBlock"]) define(page, name, { configurable: true, get: () => Fake, set: nothing });
      for (const name of ["fuckAdBlock", "blockAdBlock", "sniffAdBlock"]) define(page, name, { configurable: true, get: () => ready, set: nothing });
    },
    "popads-dummy": () => { for (const name of ["PopAds", "popns"]) { delete page[name]; try { define(page, name, { value: {} }); } catch {} } },
    "prevent-popads-net": () => { for (const name of ["PopAds", "popns"]) try { define(page, name, { set: stop, get: nothing }); } catch {} },
    "prevent-clipboard-write": (needle = "") => {
      const text = matcher(needle);
      wrap("navigator.clipboard.writeText", (target, self, args) => (text(args[0]) ? Promise.resolve() : reflect.apply(target, self, args)));
    },
    "overlay-buster": () => onReady(() => {
      let tries = 0;
      const timer = every(() => {
        const middle = document.elementFromPoint(page.innerWidth / 2, page.innerHeight / 2);
        for (let node = middle; node && node !== document.body && node !== document.documentElement; node = node.parentElement) {
          const style = getComputedStyle(node);
          if (style.position === "fixed" && Number(style.zIndex) >= 1000 && node.offsetWidth > page.innerWidth * 0.8 && node.offsetHeight > page.innerHeight * 0.8) { node.remove(); document.body.style.setProperty("overflow", "auto", "important"); break; }
        }
        if (++tries > 40) stopEvery(timer);
      }, 250);
    }),
  };
  const names = {
    "set": "set-constant", "trusted-set": "trusted-set-constant", "aopr": "abort-on-property-read", "aopw": "abort-on-property-write",
    "acs": "abort-current-script", "acis": "abort-current-script", "abort-current-inline-script": "abort-current-script", "aost": "abort-on-stack-trace",
    "aeld": "prevent-addEventListener", "addEventListener-defuser": "prevent-addEventListener",
    "nostif": "prevent-setTimeout", "no-setTimeout-if": "prevent-setTimeout", "setTimeout-defuser": "prevent-setTimeout",
    "nosiif": "prevent-setInterval", "no-setInterval-if": "prevent-setInterval", "setInterval-defuser": "prevent-setInterval",
    "norafif": "prevent-requestAnimationFrame", "no-requestAnimationFrame-if": "prevent-requestAnimationFrame",
    "nano-stb": "adjust-setTimeout", "nano-setTimeout-booster": "adjust-setTimeout", "nano-sib": "adjust-setInterval", "nano-setInterval-booster": "adjust-setInterval",
    "no-fetch-if": "prevent-fetch", "trusted-prevent-fetch": "prevent-fetch", "no-xhr-if": "prevent-xhr",
    "nowoif": "prevent-window-open", "no-window-open-if": "prevent-window-open", "window.open-defuser": "prevent-window-open",
    "rmnt": "remove-node-text", "rpnt": "replace-node-text", "trusted-rpnt": "replace-node-text", "trusted-replace-node-text": "replace-node-text",
    "ra": "remove-attr", "rc": "remove-class", "cookie-remover": "remove-cookie", "trusted-rpfr": "trusted-replace-fetch-response",
    "noeval-if": "prevent-eval-if", "silent-noeval": "noeval", "nowebrtc": "no-webrtc", "nobab": "prevent-bab", "bab-defuser": "prevent-bab",
    "nofab": "prevent-fab", "fuckadblock.js-3.2.0": "prevent-fab", "popads.net": "prevent-popads-net", "refresh-defuser": "prevent-refresh",
    "window.name-defuser": "window-name-defuser", "window.name": "window-name-defuser", "trusted-rpla": "trusted-replace-argument",
  };

  let applied = 0;
  for (const [name, ...args] of calls) {
    const fix = fixes[names[name] ?? name];
    if (!fix) continue;
    try { fix(...args); applied++; } catch {}
  }
  return applied;
}
