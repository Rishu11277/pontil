<div align="center">

<img src="docs/images/icon.png" width="112" alt="Pontil's icon, a gather of molten glass on a rod">

# Pontil

**A native macOS browser. Fast, quiet and yours to shape.**

[Download for macOS](https://github.com/Rishu11277/pontil/releases/latest) · Apple silicon · macOS 26 or later

<img src="docs/images/hero.jpg" alt="Pontil showing an article beside its glass sidebar">

</div>

Pontil is written in Swift 6 with AppKit and SwiftUI, and draws pages with the WebKit engine that ships in macOS. There is no Electron and no bundled browser, so the whole app is about 10 MB.

A pontil is the rod that holds a piece of glass while it is being shaped.

## What it does

**Tabs and Spaces**
- Tabs in a sidebar or along the top, with pins, drag and drop, and a sleep mode for tabs you aren't using
- Spaces with their own color, pins and, if you like, their own logins
- Up to three pages side by side, and Peek for a quick look at a link (⇧-click)
- Picture in Picture for any video

**One bar for everything**
- ⌘T searches the web, open tabs, history, bookmarks, your other Macs and every command
- Does sums, and can open from any app with a global shortcut
- Brave Search by default, with six others to choose from, or add your own

**Privacy**
- Blocks ads and trackers with EasyList and EasyPrivacy, compiled into WebKit's own rules
- Prefers encrypted connections, and strips tracking codes from links you copy
- Private windows that keep nothing
- No analytics and no telemetry

**Full sync, end to end encrypted**
- Spaces, pins, bookmarks, history, open tabs, passwords, extensions, shortcuts and settings
- Everything is encrypted on your Mac before it leaves. The server only stores unreadable data
- A recovery key gets you back in if you forget your password

**Everyday tools**
- Reader, passwords with Touch ID, resumable downloads, PDF export, web inspector
- Safari and many Chrome extensions, from a folder, `.zip` or `.crx`
- Ask This Page, which answers questions with Apple Intelligence on your Mac
- Shortcuts actions, a Services menu item and imports from Safari, Chrome, Arc, Brave, Edge and Firefox

<img src="docs/images/more.jpg" alt="The command bar, dark mode, split view and settings">

## Install

1. Download the `.dmg` from [Releases](https://github.com/Rishu11277/pontil/releases/latest) and drag Pontil into Applications.
2. Open it once and click **Done** when macOS says it can't check the app.
3. Go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.

Steps 2 and 3 are needed because the app isn't notarized, which takes a paid Apple developer account.

## Shortcuts

Every command can be changed under Settings › Shortcuts and Gestures.

| | | | |
|---|---|---|---|
| New tab or search | ⌘T | Split view | ⌘\\ |
| Edit address | ⌘L | Next Space | ⌥⌘→ |
| Reopen closed tab or window | ⇧⌘T | Go to Space | ⌃1 to ⌃9 |
| Show or hide the sidebar | ⌘S | Reader | ⇧⌘R |
| Copy link without trackers | ⇧⌘C | Ask This Page | ⇧⌘A |
| Pin page | ⇧⌘D | Picture in Picture | ⌥⌘P |

Swipe with two fingers on a page to go back or forward, or over the sidebar to change Space.

## What it can't do

- **Passkeys from iCloud Keychain and web push notifications.** Apple only allows these for apps it has approved.
- **Some Chrome extensions.** WebKit supports most of the extension system, but not all of it.
- **Sync cookies.** You sign in to each website once per Mac, as in Chrome.

## Build it yourself

You need Xcode 26 or later.

```
git clone https://github.com/Rishu11277/pontil
open pontil/Pontil.xcodeproj
```

| Folder | What's inside |
|---|---|
| `App` | The app: windows, tabs, views and web views |
| `PontilCore` | A Swift package for storage, encryption, sync, search, block lists and imports |
| `server` | The sync server, a Cloudflare Worker with a D1 database |
| `AppTests` | Tests that drive real windows and pages |

GitHub Actions builds and tests every change on macOS 26. To publish a new version, raise `MARKETING_VERSION` in the project, then run the Release workflow from the Actions tab.

## Run your own sync server

The server fits in Cloudflare's free plan.

```
cd server
npm install
npx wrangler login
npx wrangler d1 create pontil-sync   # paste the id it prints into wrangler.jsonc
npm run deploy
```

Then enter its address in Pontil under Settings › Account and Sync › Server. Set `INVITE_CODE` in `wrangler.jsonc` if only people with a code should be able to join.

## License

[MIT](LICENSE). See [third-party notices](THIRD-PARTY-NOTICES.md) for Readability and the block lists.
