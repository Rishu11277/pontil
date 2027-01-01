# Third-party notices

Pontil itself is [all rights reserved](LICENSE). It also relies on the work below, which stays under its own licenses.

## Readability

`App/Resources/Readability.js` is [Mozilla's Readability](https://github.com/mozilla/readability) 0.6.0, unmodified.
Copyright (c) 2010 Arc90 Inc. Licensed under the Apache License 2.0. The full text is in
[`App/Resources/Apache License 2.0.txt`](App/Resources/Apache%20License%202.0.txt) and ships inside the app.

## Public Suffix List

`PontilCore/Sources/PontilCore/Resources/suffixes.txt` holds the rules of the [Public Suffix List](https://publicsuffix.org),
without its comments. It tells which web addresses, such as `co.uk`, belong to everyone. Licensed under the
[Mozilla Public License 2.0](https://mozilla.org/MPL/2.0/). The original file is at
<https://publicsuffix.org/list/public_suffix_list.dat>.

## Filter lists

The ad blocker's engine and page fixes are Pontil's own. The filter lists are not. Pontil downloads them from their
authors while it runs, and they are not part of this repository or the app.

- [uBlock Origin's lists](https://github.com/uBlockOrigin/uAssets), GNU General Public License v3
- [EasyList, EasyPrivacy and the Fanboy lists](https://easylist.to), GNU General Public License v3 or CC BY-SA 3.0
- [Malicious URL Blocklist](https://gitlab.com/malware-filter/urlhaus-filter), from URLhaus data
- [Peter Lowe's list](https://pgl.yoyo.org/adservers/)
- Lists for other languages, each named in Settings › Ad Blocking
