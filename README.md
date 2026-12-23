<p align="center">
  <a href="https://macloving.app/apps/rebox"><img src="docs/icon.png" width="128" height="128" alt="Rebox app icon"></a>
</p>

<h1 align="center">Rebox for Mac</h1>

<p align="center"><strong>Your Resend inboxes and emails, in a Mac app.</strong></p>

<p align="center">
  <img alt="macOS: 26+" src="https://img.shields.io/badge/macOS-26%2B-1f6feb">
  <img alt="Mac: Apple silicon" src="https://img.shields.io/badge/Mac-Apple%20silicon-444">
  <img alt="License: GPL-3.0" src="https://img.shields.io/badge/License-GPL--3.0-2ea043">
  <img alt="Price: Free" src="https://img.shields.io/badge/Price-Free-8957e5">
</p>

<p align="center">
  <a href="https://macloving.app/download/rebox"><strong>Download</strong></a> ·
  <a href="https://macloving.app/apps/rebox">Website</a> ·
  <a href="#features">Features</a> ·
  <a href="#questions">Questions</a> ·
  <a href="https://macloving.app/support">Support</a>
</p>

Read and answer Resend email on your Mac. Connect several accounts, see every inbox in one list, and check whether what you sent was delivered.

<!-- screenshot: docs/screenshot-light.png and docs/screenshot-dark.png go here once they exist -->

## What it does

Rebox connects to Resend with your own API key. Add as many Resend accounts as you like and read all their inboxes together or one at a time.

All Emails lists what your team sent and received, with its status: delivered, opened, bounced and so on.

Rebox checks for new mail every few seconds while you use it, and again when your Mac wakes or goes back online. Mail you've opened can be read offline.

Use it to:

- Read every Resend inbox in one place
- See whether an email was delivered
- Answer without opening a browser

## Features

- **Several accounts:** Connect each Resend team with its own API key.
- **All inboxes:** Archive, label, search, and undo a move.
- **Delivery status:** Delivered, opened, delayed or bounced, next to each sent email.
- **Write and reply:** Replies, forwards, attachments and drafts saved in Resend.
- **Quick syncing:** Checks every few seconds, or when you press Shift-Command-N.
- **Private reading:** Remote images stay off until you load them, so senders can't tell you opened an email.

## Install

1. [Download Rebox](https://macloving.app/download/rebox) from macloving.app.
2. Open the disk image and drag Rebox to Applications.
3. Open it. Rebox checks macloving.app for updates and installs them when you agree.

The download is signed and notarized by Apple. It's free, with no Macloving account.

## Requirements

- macOS 26 or later
- A Mac with Apple silicon
- Needs a Resend account and an API key with Full access. Resend bills for its inboxes separately.

### Permissions

| Permission | Why |
| --- | --- |
| Notifications | Optional. Tells you when new mail arrives. |

## Privacy

- **Network:** Connects to Resend for your mail and to macloving.app for updates. Images in emails load from their senders only if you allow it.
- **Your data:** API keys are kept in your Mac's Keychain. Mail is kept on your Mac and goes only to Resend.
- **AI:** No AI features.

Read the full [privacy policy](https://macloving.app/privacy).

## Questions

### Which API key do I need?

One with Full access. A key that can only send can't read your inboxes.

### Can I delete emails for good?

No. Resend lets apps move conversations to Trash but not delete received emails.

### Is Rebox made by Resend?

No. It's an independent app that uses Resend's public API.

## Build from source

You need Xcode 27 or later.

```bash
git clone https://github.com/maclovingapp-org/rebox.git
cd rebox
open Rebox.xcodeproj
```

Pick the **Rebox** scheme, choose your own team under Signing & Capabilities, and press Run.

[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) explains how the code is laid out and tested.

## Help and contributing

- Found a bug or have an idea? [Open an issue](https://github.com/maclovingapp-org/rebox/issues).
- Want to send a change? Read [CONTRIBUTING.md](CONTRIBUTING.md) first.
- Found a security problem? Please report it privately. [SECURITY.md](SECURITY.md) explains how.

## More free Mac apps from Macloving

- [Capture Duo](https://macloving.app/apps/captureduo): Record your screen and yourself, then edit or share it.
- [ChatBase](https://macloving.app/apps/chatbase): Messenger and Instagram messages in one Mac window.
- [ClipboardPop](https://github.com/maclovingapp-org/ClipboardPop): A fast, private clipboard history in your menu bar.
- [Laterly](https://github.com/maclovingapp-org/Laterly): Save links to read later, and keep a clean copy of every article on your Mac.

See [all apps](https://macloving.app/apps).

## License

Rebox is released under the [GPL-3.0 license](LICENSE). Third-party parts keep their own licenses.

The Macloving and Rebox names, logos and icons are not covered by that license. Please use your own if you publish a changed version.

© 2026 Macloving, a Space Cherries LLC product.
