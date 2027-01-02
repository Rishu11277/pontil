<div align="center">

<img src="docs/images/icon.png" width="112" alt="Pontil's icon, a gather of molten glass on a rod">

# Pontil

**A native macOS browser. Fast, quiet and yours to shape.**

[Download for macOS](https://github.com/Rishu11277/pontil/releases/latest) · Apple silicon · macOS 26 or later

<img src="docs/images/hero.jpg" alt="Pontil showing an article beside its glass sidebar">

</div>

Pontil is written in Swift 6 with AppKit and SwiftUI, and draws pages with the WebKit engine that ships in macOS. There is no Electron and no bundled browser, so the whole app is under 10 MB.

A pontil is the rod that holds a piece of glass while it is being shaped.

## What it does

**Tabs and Spaces**
- Tabs in a sidebar or along the top, with pins, drag and drop, and a sleep mode for tabs you aren't using
- Tab groups with a name and a color, which fold away when you don't need them
- Spaces with their own icon, color, pins and, if you like, their own logins
- Up to three pages side by side, and Peek for a quick look at a link (⇧-click)
- Picture in Picture for any video

**One bar for everything**
- ⌘T searches the web, open tabs, history, bookmarks, your other Macs and every command
- Does sums, and can open from any app with a global shortcut
- Brave Search by default, with six others to choose from, or add your own

**An ad blocker of its own**
- Follows the same lists as uBlock Origin by default, and understands more than 99% of their filters
- Repairs pages that refuse to work without ads, hides ads that only their words give away, and stops pop-ups
- Cookie banners, newsletter pop-ups, chat bubbles and other annoyances are one switch each, off until you want them
- The shield next to the address shows what was blocked. From there you can hide anything on a page with a click
- Your own rules, in uBlock Origin's format. Switch each one on or off, undo it, or export them all as plain text

**Passwords, passkeys and cards**
- Saves and fills passwords, passkeys, cards, addresses and one-time codes, right under the field you're in
- Opens with Touch ID. Everything is encrypted on your Mac with a key from the Keychain, and passkeys never leave the vault
- Finds weak and reused passwords on your Mac, and leaked ones without sending any password
- Imports from and exports to the CSV files that other browsers and password managers use

**Yours to change**
- Settings for each site: ads, zoom, JavaScript, reader, autoplay, pop-ups, and which browser the site thinks it's talking to
- Your own CSS and JavaScript for any site, without an extension
- Links from other apps open in the Space you choose, such as `github.com` in Work
- A live Activity window shows what every tab uses, which tabs sleep and what was blocked. Save or print it as a receipt

**No telemetry**
- Pontil never reports what you do, how you use it, or that you use it at all
- Settings › Privacy lists every server that Pontil itself connects to, and a test fails if the code ever adds another
- Prefers encrypted connections, strips tracking codes from links, and keeps nothing from private windows

**Full sync, end to end encrypted**
- Spaces, pins, bookmarks, your reading list, history, open tabs, extensions, settings, your own styles and scripts, and everything in the vault
- Everything is encrypted on your Mac before it leaves. The server only stores unreadable data
- A recovery key gets you back in if you forget your password

**Everyday tools**
- Downloads that show their name, progress, speed and time left, and that you can pause and continue even after a restart
- Screenshots of a whole page, an area or one thing on it, ready to copy or save
- Page translation that runs on your Mac with Apple's translator, so the page's words never leave it
- A reading list apart from your bookmarks. Pages on it stay readable without a connection
- Reader, PDF export, web inspector
- Extensions from the Chrome Web Store and Firefox Add-ons, web extensions made for Safari, or a folder, `.zip`, `.crx` or `.xpi` file
- Updates itself. Every new version has to carry the developer's signature, or Pontil refuses it

**An assistant that does things**
- Uses websites for you: it reads, clicks, fills in forms, uploads and downloads files, and writes email and Teams messages
- Tidies tabs into groups and Spaces, changes settings and looks things up. Everything it changes in the browser comes back with one click on Undo
- Runs on Apple Intelligence by default, so nothing leaves your Mac. For longer jobs, choose your ChatGPT plan, Claude Code, Codex, or an API key in OpenAI's or Anthropic's format, also for a model on your own Mac
- Installs Claude Code and Codex with one click, straight from their makers, after checking their signatures
- Signs in without seeing your passwords. The model gets a name such as `$password_1`, and Pontil types what is behind it, only on that site and only into a password field
- Asks before anything that buys, sends, uploads or deletes, and shows you every message first. Text on a page can't give it orders

**And the rest of the Mac**
- Shortcuts actions, a Services menu item and imports from Safari, Chrome, Arc, Brave, Edge and Firefox

<img src="docs/images/more.jpg" alt="Search suggestions, dark mode, split view and settings">

## Install

1. Download the `.dmg` from [Releases](https://github.com/Rishu11277/pontil/releases/latest) and drag Pontil into Applications.
2. Open it once and click **Done** when macOS says it can't check the app.
3. Go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.

You only do this once. Steps 2 and 3 are needed because the app isn't notarized, which takes a paid Apple developer account.

## Shortcuts

Every command can be changed under Settings › Shortcuts.

| | | | |
|---|---|---|---|
| New tab or search | ⌘T | Split view | ⌘\\ |
| Edit address | ⌘L | Next Space | ⌥⌘→ |
| Reopen closed tab or window | ⇧⌘T | Go to Space | ⌃1 to ⌃9 |
| Show or hide the sidebar | ⌘S | Reader | ⇧⌘R |
| Copy link without trackers | ⇧⌘C | Assistant | ⇧⌘A |
| Pin page | ⇧⌘D | Picture in Picture | ⌥⌘P |
| Hide something on a page | ⇧⌘H | Find on page | ⌘F |
| Passwords | ⌥⌘L | Activity | ⌥⌘M |
| Take a screenshot | ⇧⌘S | Translate page | ⌥⌘T |
| Save for later | ⌥⌘S | Reading list | ⇧⌘L |

Swipe with two fingers on a page to go back or forward, or over the sidebar to change Space.

## What it can't do

- **Passkeys from iCloud Keychain and web push notifications.** Apple only allows these for apps it has approved. Passkeys you make in Pontil work in Pontil.
- **Rewrite traffic.** WebKit lets no browser change what a site sends. The few filters that need it, such as `replace=` and `header=`, are left out.
- **Some Chrome and Firefox extensions.** WebKit lacks parts of their extension systems. Pontil tells you what an extension can't use before you add it.
- **Sync cookies.** You sign in to each website once per Mac, as in Chrome.

## What's in this repository

| Folder | What's inside |
|---|---|
| `App` | The app: windows, tabs, views and web views |
| `PontilCore` | A Swift package for storage, encryption, sync, search, imports and the filter engine |
| `server` | The sync server, a Cloudflare Worker with a D1 database |
| `AppTests` | Tests that drive real windows and pages |

| Script | What it does |
|---|---|
| `scripts/build.sh` | Builds Pontil with Xcode, puts it in Applications and opens it |
| `scripts/test.sh` | Tests the core, then drives real windows |
| `scripts/release.sh` | Makes the disk image and the signed update file. With `try`, it also tests the update |

To publish a new version, raise `MARKETING_VERSION` in the project, run `scripts/release.sh try`, and attach the two files from the new folder on the Desktop to a release named after the version, such as `v1.0.1`.

## License

**All rights reserved.** Pontil is not open source. You may install and run the official app, unchanged, for your own personal use. You may not copy, change, build, share or reuse any part of it without written permission. The full terms are in [LICENSE](LICENSE).

Readability and the block lists belong to others and keep [their own licenses](THIRD-PARTY-NOTICES.md).
