// Runs before an extension's own code. It adds the parts of Chrome's interface that WebKit does not have, so that an extension which only
// mentions one of them keeps running. Reading from a stand-in gives nothing, and asking it to do something fails politely.
(() => {
  "use strict";
  const roots = [globalThis.chrome, globalThis.browser].filter((root, index, all) => root && all.indexOf(root) === index);
  if (!roots.length) return;

  const define = (target, key, value) => {
    try {
      if (target[key] !== undefined) return;
      Object.defineProperty(target, key, { value, configurable: true, enumerable: true, writable: true });
    } catch {}
  };

  const event = () => {
    const nothing = () => {};
    return {
      addListener: nothing, removeListener: nothing, hasListener: () => false, hasListeners: () => false,
      addRules: nothing, removeRules: nothing, getRules: nothing,
    };
  };

  // Answers the way Chrome does: through the callback when there is one, otherwise as a promise.
  const answer = (args, value) => {
    const callback = args[args.length - 1];
    if (typeof callback === "function") {
      setTimeout(() => callback(value), 0);
      return undefined;
    }
    return Promise.resolve(value);
  };

  const isName = (key) => typeof key === "string" && !["then", "toJSON", "constructor", "prototype"].includes(key);

  // Any name on a missing area becomes an event, a list of constants or a function that finds nothing.
  const area = (known = {}) =>
    new Proxy(known, {
      get(target, key) {
        if (key in target || !isName(key)) return target[key];
        if (/^on[A-Z]/.test(key)) return (target[key] = event());
        if (/^[A-Z]/.test(key)) return (target[key] = new Proxy({}, { get: (_, name) => (isName(name) ? name.toLowerCase() : undefined) }));
        return (target[key] = (...args) => answer(args, undefined));
      },
    });

  const none = (...args) => answer(args, []);
  const areas = {
    bookmarks: () => area({ search: none, getTree: none, getChildren: none, getRecent: none, get: none }),
    history: () => area({ search: none, getVisits: none }),
    downloads: () => area({ search: none, download: (options, ...rest) => (globalThis.chrome.tabs?.create({ url: options.url, active: false }), answer(rest, 0)) }),
    sessions: () => area({ getRecentlyClosed: none, getDevices: none, MAX_SESSION_RESULTS: 25 }),
    topSites: () => area({ get: none }),
    tabGroups: () => area({ query: none, TAB_GROUP_ID_NONE: -1 }),
    management: () => {
      const self = () => ({ id: globalThis.chrome.runtime.id, name: globalThis.chrome.runtime.getManifest().name, enabled: true, installType: "normal", type: "extension" });
      return area({ getAll: none, getSelf: (...args) => answer(args, self()) });
    },
    notifications: () => area({
      create: (...args) => answer(args, typeof args[0] === "string" ? args[0] : "pontil"), getAll: (...args) => answer(args, {}), getPermissionLevel: (...args) => answer(args, "denied"),
    }),
    idle: () => area({ queryState: (seconds, ...rest) => answer(rest, "active"), IdleState: { ACTIVE: "active", IDLE: "idle", LOCKED: "locked" } }),
    sidePanel: () => {
      let path;
      const open = (...args) => {
        const page = path ?? globalThis.chrome.runtime.getManifest().side_panel?.default_path;
        if (page) globalThis.chrome.tabs?.create({ url: globalThis.chrome.runtime.getURL(page) });
        return answer(args, undefined);
      };
      return area({ open, setOptions: (options, ...rest) => ((path = options?.path ?? path), answer(rest, undefined)), getPanelBehavior: (...args) => answer(args, {}) });
    },
    sidebarAction: () => {
      const open = (...args) => {
        const page = globalThis.chrome.runtime.getManifest().sidebar_action?.default_panel;
        if (page) globalThis.chrome.tabs?.create({ url: globalThis.chrome.runtime.getURL(page) });
        return answer(args, undefined);
      };
      return area({ open, toggle: open, isOpen: (...args) => answer(args, false), getPanel: (...args) => answer(args, "") });
    },
    contextualIdentities: () => area({ query: none }),
    theme: () => area({ getCurrent: (...args) => answer(args, {}) }),
    userScripts: () => area({ getScripts: none }),
    system: () => area({ cpu: area(), memory: area(), display: area({ getInfo: none }), storage: area({ getInfo: none }) }),
    privacy: () => area({ network: area(), services: area(), websites: area() }),
    enterprise: () => area({ deviceAttributes: area(), platformKeys: area() }),
  };

  const missing = globalThis.__pontilMissing ?? [];
  delete globalThis.__pontilMissing;
  const names = { devtools: null, newtab: null, webRequestBlocking: null };
  for (const root of roots) {
    for (const name of missing) if (names[name] !== null) define(root, name, (areas[name] ?? area)());

    // Smaller gaps in areas that WebKit does have.
    const fill = (target, events, functions = {}) => {
      if (!target) return;
      for (const name of events) define(target, name, event());
      for (const [name, value] of Object.entries(functions)) define(target, name, value);
    };
    fill(root.runtime, ["onSuspend", "onSuspendCanceled", "onUpdateAvailable", "onRestartRequired", "onConnectExternal", "onMessageExternal", "onUserScriptMessage", "onUserScriptConnect"], {
      setUninstallURL: (url, ...rest) => answer(rest, undefined),
      requestUpdateCheck: (...args) => answer(args, { status: "no_update" }),
      getContexts: (filter, ...rest) => answer(rest, []),
      restart: () => {},
    });
    fill(root.tabs, ["onZoomChange", "onHighlighted"], {
      TAB_ID_NONE: -1, TAB_INDEX_NONE: -1,
      group: (options, ...rest) => answer(rest, -1), ungroup: (ids, ...rest) => answer(rest, undefined),
      discard: (id, ...rest) => answer(rest, undefined), move: (id, options, ...rest) => answer(rest, undefined),
    });
    fill(root.windows, ["onBoundsChanged"], { WINDOW_ID_NONE: -1, WINDOW_ID_CURRENT: -2 });
    const action = root.action ?? root.browserAction;
    fill(action, ["onUserSettingsChanged"], {
      getUserSettings: (...args) => answer(args, { isOnToolbar: true }), setBadgeTextColor: (options, ...rest) => answer(rest, undefined),
      setBadgeBackgroundColor: (options, ...rest) => answer(rest, undefined),
    });
    fill(root.extension, [], {
      isAllowedIncognitoAccess: (...args) => answer(args, false), isAllowedFileSchemeAccess: (...args) => answer(args, false), getViews: () => [],
    });
    fill(root.webNavigation, ["onHistoryStateUpdated", "onReferenceFragmentUpdated", "onCreatedNavigationTarget", "onTabReplaced"]);
    fill(root.webRequest, ["onAuthRequired", "onActionIgnored"]);
    fill(root.commands, ["onCommand", "onChanged"], { getAll: none });
    fill(root.notifications, ["onClicked", "onClosed", "onButtonClicked", "onPermissionLevelChanged", "onShowSettings"], {
      getAll: (...args) => answer(args, {}), getPermissionLevel: (...args) => answer(args, "granted"),
    });
    fill(root.contextMenus ?? root.menus, ["onClicked", "onShown", "onHidden"], { ACTION_MENU_TOP_LEVEL_LIMIT: 6 });
    fill(root.storage, ["onChanged"], {
      managed: { get: (keys, ...rest) => answer(typeof keys === "function" ? [keys] : rest, {}), getBytesInUse: (...args) => answer(args, 0), onChanged: event() },
    });
  }
})();
