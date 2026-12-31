The first release of Pontil, a native macOS browser on Apple's WebKit engine.

**Needs** a Mac with Apple silicon and macOS 26 or later.

**Install**

1. Open the `.dmg` and drag Pontil into Applications.
2. Open Pontil once. macOS says it can't check the app, because this build isn't notarized by Apple. Click **Done**.
3. Open **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.

You only do this once per version.

To check your download, compare it with the `.sha256` file:

```
shasum -a 256 -c Pontil-*.dmg.sha256
```

**License**

All rights reserved. The app is for personal, non-commercial use. See [LICENSE](https://github.com/Rishu11277/pontil/blob/main/LICENSE).
