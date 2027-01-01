// Keeps the person's own style sheets on a page. Runs in Pontil's own JavaScript world.
globalThis.pontilStyle ??= (() => {
  "use strict";
  const sheets = new Map();
  const keep = () => {
    const missing = [...sheets.values()].filter((sheet) => !document.adoptedStyleSheets.includes(sheet));
    if (missing.length) document.adoptedStyleSheets = [...document.adoptedStyleSheets, ...missing];
  };
  // A page that sets a list of its own drops these, so look again once it has settled.
  document.addEventListener("DOMContentLoaded", keep);
  addEventListener("load", () => { keep(); setTimeout(keep, 1500); });
  return (id, css) => {
    const old = sheets.get(id);
    if (css === null) {
      sheets.delete(id);
      if (old) document.adoptedStyleSheets = [...document.adoptedStyleSheets].filter((sheet) => sheet !== old);
      return;
    }
    const sheet = old ?? new CSSStyleSheet();
    sheets.set(id, sheet);
    sheet.replaceSync(css);
    keep();
  };
})();
