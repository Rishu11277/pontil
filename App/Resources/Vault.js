// Finds the fields that Pontil's vault can fill, and fills them. Runs in Pontil's own JavaScript world: pages cannot see
// or call anything here, and nothing is filled in before the person picks it from Pontil's menu.
(() => {
  "use strict";
  const post = (message) => webkit.messageHandlers.pontil.postMessage(message);
  const clean = (text) => (text ?? "").replace(/\s+/g, " ").trim();

  // ---- What a field is for

  const isOpen = (node) => (node instanceof HTMLInputElement || node instanceof HTMLSelectElement || node instanceof HTMLTextAreaElement) && !node.disabled && !node.readOnly && node.type !== "hidden";
  const isVisible = (node) => node.getClientRects().length > 0 && getComputedStyle(node).visibility !== "hidden";
  const scopeOf = (node) => node?.form ?? node?.getRootNode?.() ?? document;
  const fieldsIn = (scope) => [...scope.querySelectorAll("input, select, textarea")].filter((node) => isOpen(node) && isVisible(node));
  const typeOf = (node) => (node instanceof HTMLInputElement ? node.type : node instanceof HTMLSelectElement ? "select" : "textarea");
  const isText = (node) => ["text", "email", "tel", "url", "number", "month", "password", "select", "textarea"].includes(typeOf(node));
  // A label can wrap its menu. Then its text includes every choice, which says nothing about the field.
  const labelOf = (node) => {
    const label = node.labels?.[0], text = label?.innerText ?? "";
    return clean(label?.contains(node) && node instanceof HTMLSelectElement ? text.replace(node.innerText, " ") : text).slice(0, 80);
  };
  const wordsOf = (node) => [node.name, node.id, node.getAttribute("aria-label"), node.placeholder, node.dataset?.testid, labelOf(node)].filter(Boolean).join(" ").replace(/([a-z])([A-Z])/g, "$1 $2").replace(/[_\-.[\]]+/g, " ").toLowerCase();

  const known = new Set([
    "username", "current-password", "new-password", "one-time-code", "cc-number", "cc-name", "cc-given-name", "cc-family-name", "cc-exp", "cc-exp-month", "cc-exp-year", "cc-csc", "name", "given-name",
    "additional-name", "family-name", "organization", "email", "tel", "tel-national", "street-address", "address-line1", "address-line2", "address-level1", "address-level2", "postal-code", "country",
    "country-name",
  ]);
  const addressKinds = new Set([...known].filter((name) => /^(name|given-name|additional-name|family-name|organization|email|tel|tel-national|street|address|postal|country)/.test(name)));

  const cardWords = [
    ["cc-csc", /\b(cvc|cvv|csc|cvn|cid)\d?\b|card (verification|security) (code|number|value)|security code/],
    ["cc-exp-month", /exp\w* (month|mm)\b|\bmonth\b.*exp|card month|cc month/],
    ["cc-exp-year", /exp\w* (year|yy(yy)?)\b|\byear\b.*exp|card year|cc year/],
    ["cc-exp", /\bexp(iry|iration|ires|iring)?\b|\bmm ?\/ ?yy/],
    ["cc-number", /\b(card|cc|credit|debit) ?(number|num|no|nr)\b|\bcardnumber\b|\bccnum(ber)?\b/],
    ["cc-name", /name on (the )?card|card ?holder|\bcc ?name\b/],
  ];
  const addressWords = [
    ["email", /\be ?mail\b/], ["tel", /\b(phone|mobile|telephone|tel)\b/], ["given-name", /\b(first|given) ?name\b|\bfname\b/], ["family-name", /\b(last|family|sur) ?name\b|\bsurname\b|\blname\b/],
    ["organization", /\b(company|organi[sz]ation)\b/], ["address-line2", /address ?(line)? ?2|\b(apt|apartment|suite|unit)\b/], ["address-line1", /address ?(line)? ?1|\bstreet\b|\baddress\b/],
    ["postal-code", /\b(zip|postal|postcode|pincode|pin code)\b/], ["address-level2", /\b(city|town)\b/], ["address-level1", /\b(state|province|region)\b/], ["country", /\bcountry\b/], ["name", /\b(full |your )?name\b/],
  ];
  const codeWords = /\b(otp|totp|2fa|mfa|one ?time|two ?factor|verification code|auth(entication|enticator)? code|security code|login code|sms code|passcode)\b/;

  const namedKind = (node) => (node.getAttribute("autocomplete") ?? "").toLowerCase().split(/\s+/).findLast((name) => known.has(name));
  const guess = (words, list) => list.find(([, test]) => test.test(words))?.[0];

  /// Everything in a form, each field with what it is for.
  function read(scope) {
    const fields = fieldsIn(scope).filter(isText), found = new Map();
    const hasNamedCard = fields.some((node) => namedKind(node)?.startsWith("cc-")), hasCard = hasNamedCard || fields.some((node) => guess(wordsOf(node), cardWords) === "cc-number");
    for (const node of fields) {
      const words = wordsOf(node), type = typeOf(node);
      let kind = namedKind(node);
      if (!kind && hasCard) kind = guess(words, cardWords);
      if (!kind && type === "password") kind = codeWords.test(words) && node.maxLength > 0 && node.maxLength < 9 ? "one-time-code" : "password";
      if (!kind && !hasCard && codeWords.test(words) && ["text", "tel", "number"].includes(type)) kind = "one-time-code";
      if (kind) found.set(node, kind);
    }
    // A form is an address only if it clearly asks for one. A lone field for an email is usually for signing in.
    const guesses = new Map(fields.filter((node) => !found.has(node)).map((node) => [node, guess(wordsOf(node), addressWords)]).filter(([, kind]) => kind));
    const places = [...found.values(), ...guesses.values()].filter((kind) => /^(street|address|postal|country)/.test(kind));
    if (new Set(places).size > 1) for (const [node, kind] of guesses) found.set(node, kind);
    return found;
  }

  const passwordKinds = new Set(["password", "current-password", "new-password"]);
  const passwordsIn = (scope) => [...read(scope)].filter(([, kind]) => passwordKinds.has(kind)).map(([node]) => node);
  /// Whether a form without a password is the first step of signing in, and not a newsletter or a contact form.
  function isSignIn(scope) {
    if (scope.querySelector("textarea")) return false;
    const buttons = [...scope.querySelectorAll("button, input[type=submit], [role=button]")].slice(0, 12).map((node) => clean(node.innerText || node.value));
    const places = [scope.action, scope.id, scope.name, location.pathname, location.hostname].filter((text) => typeof text === "string").join(" ");
    return buttons.some((text) => /^(next|continue|log ?in|sign ?in|(continue|sign in|log in) with e?-?mail)$/i.test(text)) || /\b(log-?in|sign-?in|signon|sso|auth|identifier|accounts?)\b/i.test(places.replace(/_/g, "-"));
  }
  /// The field for the name of the account: the one that says so, or the last text field before the password.
  function usernameFor(password, scope) {
    const fields = fieldsIn(scope).filter((node) => ["text", "email", "tel"].includes(typeOf(node)));
    const isNamed = (node) => /\b(username|email)\b/.test((node.autocomplete ?? "").toLowerCase());
    const isLikely = (node) => isNamed(node) || /\b(user ?name|user ?id|login|log ?in|sign ?in|e ?mail|account|identifier|member ?(id|number))\b/.test(wordsOf(node));
    if (!password) return fields.find((node) => /\b(username|webauthn)\b/.test((node.autocomplete ?? "").toLowerCase())) ?? (fields.length < 3 && isSignIn(scope) ? fields.find(isLikely) : null) ?? null;
    const before = fields.filter((node) => password.compareDocumentPosition(node) & Node.DOCUMENT_POSITION_PRECEDING);
    return before.findLast(isNamed) ?? before.findLast(isLikely) ?? before.at(-1) ?? null;
  }
  const isNew = (field, scope) => {
    const named = namedKind(field);
    if (named === "new-password") return true;
    if (named === "current-password") return false;
    return passwordsIn(scope).filter((node) => namedKind(node) !== "current-password").length > 1 || /\b(new|create|choose|confirm|repeat) (a )?(new )?password\b/.test(wordsOf(field));
  };

  function purposeOf(field) {
    if (!isOpen(field) || !isText(field)) return null;
    const scope = scopeOf(field), kind = read(scope).get(field), passwords = passwordsIn(scope);
    if (passwordKinds.has(kind)) return { kind: "login", isNew: isNew(field, scope), isPassword: true, longest: field.maxLength > 0 ? field.maxLength : 0 };
    if (kind === "one-time-code") return { kind: "code" };
    if (kind?.startsWith("cc-")) return { kind: "card" };
    if (field === usernameFor(passwords[0], scope)) {
      // On a page for a new account there is nothing to sign in with yet.
      const isSigningUp = passwords.length > 0 && passwords.every((node) => isNew(node, scope));
      if (!isSigningUp) return { kind: "login", isNew: false, isPassword: false, longest: 0 };
    }
    return addressKinds.has(kind) ? { kind: "address" } : null;
  }

  // ---- Telling Pontil where the person is

  let current = null, isFilling = false, toldAt = 0;
  const placeOf = (field) => {
    const { x, y, width, height } = field.getBoundingClientRect();
    let left = x, top = y;
    // Frames of the same site can tell where they are. For others, Pontil shows its menu in the corner.
    try {
      for (let view = window; view !== window.top; view = view.parent) {
        const frame = view.frameElement;
        if (!frame) return null;
        const box = frame.getBoundingClientRect();
        left += box.x + frame.clientLeft; top += box.y + frame.clientTop;
      }
    } catch { return null; }
    return [left, top, width, height];
  };
  const tell = (field) => {
    const purpose = purposeOf(field);
    if (!purpose) return;
    current = field;
    // A new password that is already there needs no suggestion. Clearing the field brings the menu back.
    if (purpose.isNew && purpose.isPassword && field.value) return;
    toldAt = performance.now();
    post({ type: "field", ...purpose, place: placeOf(field) });
  };
  const leave = () => { if (current) { current = null; post({ type: "field-left" }); } };
  const target = (event) => event.composedPath()[0];

  document.addEventListener("focusin", (event) => { if (event.isTrusted && !isFilling) tell(target(event)); }, true);
  // A click into a field that already has the cursor asks for the menu again.
  document.addEventListener("click", (event) => { if (event.isTrusted && !isFilling && target(event) === current && target(event).value === "" && performance.now() - toldAt > 400) tell(current); }, true);
  document.addEventListener("focusout", (event) => { if (event.isTrusted && !isFilling) leave(); }, true);
  // Someone who types does not need the menu. Clearing the field brings it back.
  document.addEventListener("input", (event) => {
    if (!event.isTrusted || isFilling || !current) return;
    if (target(event)?.value === "") tell(current); else post({ type: "field-typed" });
  }, { capture: true, passive: true });
  // While the menu is open, the arrow keys, Return and Escape belong to it. 1 means open, 2 that something is chosen.
  let menu = 0;
  addEventListener("keydown", (event) => {
    if (!event.isTrusted || !menu || target(event) !== current) return;
    if (!["ArrowDown", "ArrowUp", "Escape"].includes(event.key) && !(event.key === "Enter" && menu === 2)) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    post({ type: "field-key", key: event.key });
  }, true);
  let waiting = 0;
  const moved = () => {
    if (!current || waiting) return;
    waiting = requestAnimationFrame(() => { waiting = 0; if (current) post({ type: "field-moved", place: placeOf(current) }); });
  };
  addEventListener("scroll", moved, { capture: true, passive: true });
  addEventListener("resize", moved, { passive: true });

  // ---- Noticing what was typed, so Pontil can offer to keep it

  const digits = (text) => (text ?? "").replace(/\D/g, "");
  const isCardNumber = (text) => {
    const number = digits(text);
    if (number.length < 12 || number.length > 19 || /^(\d)\1+$/.test(number)) return false;
    const sum = [...number].reverse().reduce((total, digit, index) => { const value = Number(digit) * (index % 2 ? 2 : 1); return total + (value > 9 ? value - 9 : value); }, 0);
    return sum % 10 === 0;
  };
  let typedName = "", lastCard = "";
  const roots = new Set([document]);
  document.addEventListener("focusin", (event) => { const root = target(event)?.getRootNode?.(); if (root instanceof ShadowRoot) roots.add(root); }, true);

  function noticeLogin(scope) {
    const field = passwordsIn(scope).findLast((node) => node.value);
    const name = clean(usernameFor(field ?? null, scope)?.value);
    if (!field) {
      if (name && name !== typedName) { typedName = name; post({ type: "login-name", username: name }); }
      return;
    }
    // When a password is changed, the new one counts.
    const fresh = passwordsIn(scope).filter((node) => node.value && isNew(node, scope));
    post({ type: "login-submit", username: name || typedName, password: (fresh.at(-1) ?? field).value, isChange: fresh.length > 0 });
  }
  function noticeCard(scope) {
    const fields = read(scope), value = (kind) => { const node = [...fields].find(([item, its]) => its === kind && item.value)?.[0]; return node instanceof HTMLSelectElement ? node.value || node.selectedOptions[0]?.text : node?.value; };
    const number = digits(value("cc-number"));
    if (!isCardNumber(number) || number === lastCard) return;
    const expiry = value("cc-exp") ?? [value("cc-exp-month"), value("cc-exp-year")].filter(Boolean).join("/");
    if (!expiry) return;
    lastCard = number;
    post({ type: "card-typed", number, expiry, holder: clean(value("cc-name") ?? [value("cc-given-name"), value("cc-family-name")].filter(Boolean).join(" ")) });
  }
  const notice = () => { for (const root of roots) { try { noticeLogin(root); noticeCard(root); } catch {} } };
  document.addEventListener("submit", (event) => { if (event.isTrusted) notice(); }, true);
  document.addEventListener("keydown", (event) => { if (event.isTrusted && event.key === "Enter" && target(event) instanceof HTMLInputElement) notice(); }, true);
  document.addEventListener("click", (event) => {
    if (event.isTrusted && event.composedPath().some((node) => node instanceof HTMLButtonElement || (node instanceof HTMLInputElement && ["submit", "button", "image"].includes(node.type)) || node.getAttribute?.("role") === "button")) notice();
  }, true);
  // Payment forms often live in a frame of their own, whose button is outside of it.
  document.addEventListener("change", (event) => { if (event.isTrusted && target(event) instanceof HTMLElement) { try { noticeCard(scopeOf(target(event))); } catch {} } }, true);

  // ---- Filling

  function set(field, value) {
    if (!field || value === undefined || value === null || value === "") return false;
    field.focus();
    if (field instanceof HTMLSelectElement) {
      const wanted = [value].flat().map((text) => String(text).toLowerCase()), options = [...field.options];
      const match = options.find((option) => wanted.includes(option.value.toLowerCase())) ?? options.find((option) => wanted.includes(clean(option.text).toLowerCase()))
        ?? options.find((option) => wanted.some((text) => /^\d+$/.test(text) && Number(option.value || NaN) === Number(text))) ?? options.find((option) => wanted.some((text) => text.length > 2 && clean(option.text).toLowerCase().includes(text)));
      if (!match) return false;
      Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype, "value").set.call(field, match.value);
    } else {
      const text = String([value].flat()[0]), kind = field instanceof HTMLTextAreaElement ? HTMLTextAreaElement : HTMLInputElement;
      Object.getOwnPropertyDescriptor(kind.prototype, "value").set.call(field, field.maxLength > 0 ? text.slice(0, field.maxLength) : text);
    }
    for (const name of ["input", "change"]) field.dispatchEvent(new Event(name, { bubbles: true, composed: true }));
    return true;
  }
  /// Filling moves the cursor around, which must not open the menu again.
  function quietly(work) {
    isFilling = true;
    try { return work(); } finally { setTimeout(() => { isFilling = false; }, 60); }
  }
  const startingPoint = () => (current?.isConnected ? current : null);

  function fillLogin(username, password) {
    return quietly(() => {
      const start = startingPoint(), scope = start ? scopeOf(start) : document, passwords = passwordsIn(scope);
      const field = passwords.includes(start) ? start : passwords.find((node) => !isNew(node, scope)) ?? passwords[0];
      const user = usernameFor(field ?? null, scope) ?? (start && !passwords.includes(start) ? start : null);
      const hasName = set(user, username), hasPassword = set(field, password);
      return hasName || hasPassword;
    });
  }

  globalThis.pontil = {
    ...globalThis.pontil,
    fill: fillLogin,
    menuChanged(state) { menu = state; },
    username() { const start = startingPoint(), scope = start ? scopeOf(start) : document; return clean(usernameFor(start ?? passwordsIn(scope)[0] ?? null, scope)?.value); },

    fillNewPassword(password) {
      return quietly(() => {
        const start = startingPoint(), scope = start ? scopeOf(start) : document, passwords = passwordsIn(scope).filter((node) => node === start || namedKind(node) !== "current-password");
        return passwords.map((node) => set(node, password)).some(Boolean);
      });
    },

    fillCode(code) {
      return quietly(() => {
        const start = startingPoint(), scope = start ? scopeOf(start) : document;
        const field = start ?? [...read(scope)].find(([, kind]) => kind === "one-time-code")?.[0];
        if (!field) return false;
        // Some sites have a box for every digit.
        const boxes = fieldsIn(scope).filter((node) => node instanceof HTMLInputElement && node.maxLength === 1);
        if (field.maxLength === 1 && boxes.length >= code.length) return boxes.slice(0, code.length).map((node, index) => set(node, code[index])).every(Boolean);
        return set(field, code);
      });
    },

    fillCard(card) {
      return quietly(() => {
        const start = startingPoint(), fields = read(start ? scopeOf(start) : document);
        const month = String(card.month).padStart(2, "0"), year = String(card.year), names = clean(card.holder).split(" ");
        let count = 0;
        for (const [node, kind] of fields) {
          const words = `${node.placeholder ?? ""} ${labelOf(node)}`.toLowerCase();
          const isLong = /y{4}/.test(words) || node.maxLength === 7 || node.maxLength === 9;
          const value = {
            "cc-number": card.number, "cc-name": card.holder, "cc-given-name": names[0], "cc-family-name": names.slice(1).join(" "), "cc-csc": card.code,
            "cc-exp-month": card.month ? (node instanceof HTMLSelectElement ? [month, String(card.month)] : month) : "",
            "cc-exp-year": card.year ? (node instanceof HTMLSelectElement ? [year, year.slice(-2)] : node.maxLength === 2 || (/\byy\b/.test(words) && !/y{4}/.test(words)) ? year.slice(-2) : year) : "",
            "cc-exp": card.month && card.year ? (typeOf(node) === "month" ? `${year}-${month}` : `${month}/${isLong ? year : year.slice(-2)}`) : "",
          }[kind];
          if (kind.startsWith("cc-") && set(node, value)) count += 1;
        }
        return count > 0;
      });
    },

    fillAddress(address) {
      return quietly(() => {
        const start = startingPoint(), names = clean(address.name).split(" "), fields = read(start ? scopeOf(start) : document);
        const hasSecondLine = [...fields.values()].includes("address-line2");
        let count = 0;
        for (const [node, kind] of fields) {
          const value = {
            name: address.name, "given-name": names[0], "additional-name": names.length > 2 ? names.slice(1, -1).join(" ") : "", "family-name": names.length > 1 ? names.at(-1) : "", organization: address.company,
            email: address.email, tel: address.phone, "tel-national": address.phone, "street-address": [address.street, address.street2].filter(Boolean).join(node instanceof HTMLTextAreaElement ? "\n" : ", "),
            "address-line1": hasSecondLine ? address.street : [address.street, address.street2].filter(Boolean).join(", "), "address-line2": address.street2, "address-level2": address.city,
            "address-level1": node instanceof HTMLSelectElement ? [address.region, address.regionName].filter(Boolean) : address.region, "postal-code": address.postalCode,
            country: node instanceof HTMLSelectElement ? [address.country, address.countryName] : address.countryName, "country-name": [address.countryName, address.country],
          }[kind];
          if (addressKinds.has(kind) && (!node.value || node === start || node instanceof HTMLSelectElement) && set(node, value)) count += 1;
        }
        return count > 0;
      });
    },
  };

  // ---- Passkeys. The page asks through Passkeys.js, and Pontil answers.

  document.addEventListener("pontil-passkey-ask", async (event) => {
    let question;
    try { question = JSON.parse(String(event.detail)); } catch { return; }
    if (typeof question?.id !== "string") return;
    let answer;
    try {
      answer = JSON.parse(await webkit.messageHandlers.passkeys.postMessage({ id: question.id, action: String(question.action), options: JSON.stringify(question.options ?? {}), isEager: Boolean(navigator.userActivation?.isActive) }));
    } catch { answer = { error: "NotAllowedError" }; }
    document.dispatchEvent(new CustomEvent("pontil-passkey-answer", { detail: JSON.stringify({ ...answer, for: question.id }) }));
  }, true);
})();
