# Higgsfield Usage Widget

A lightweight macOS menu bar app + desktop widget that shows your Higgsfield
credits in Higgsfield's own look — a ring for what is left since your last
top-up, today / 7-day spend, how many days the balance lasts at that pace, and
net spend per model (refunds for failed generations are subtracted). Several
Higgsfield accounts can be connected and switched from the header.

Data comes from the official `higgsfield` CLI (`higgsfield account status`,
`higgsfield account transactions`) — no API keys, no cookies, read-only.

## Requirements

- macOS 14 (Sonoma) or newer, Apple Silicon
- Node.js — the CLI ships as an npm package

You do **not** need to install the `higgsfield` CLI yourself. If it is missing,
the popover shows an **Install higgsfield CLI** button that runs
`npm install -g @higgsfield/cli` for you and disappears once it worked. Only if
Node.js itself is absent does the card send you to nodejs.org first.

The app finds the CLI wherever npm put it — Homebrew, the official Node
installer, a custom `npm prefix`, nvm, fnm or Volta — so a working `higgsfield`
in your terminal is enough.

You do **not** need to be signed in on the command line either. The app keeps
its own session (see [Why it has its own login](#why-it-has-its-own-login)) —
click **Sign in to Higgsfield** in the popover on first launch.

Because that session is its own, it also starts without a billing workspace,
and the CLI reports no credits until one is picked. The popover handles that
too: **Choose workspace** selects it outright when the account has exactly one,
and otherwise lists them with their credit balances.

## Install

```bash
git clone <repo-url>
cd higgsfield-usage-widget
./install.sh        # builds, installs to /Applications, offers a login item
```

The app is ad-hoc signed, not notarized. On first launch macOS will refuse to
open it: **right-click the app → Open → Open**. If it still refuses:

```bash
xattr -dr com.apple.quarantine "/Applications/Higgsfield Usage.app"
```

Then click the glyph in the menu bar and sign in. Opening the app again from
Finder or Spotlight also opens the panel.

## Build

```bash
./build.sh          # compile app + widget bundle
./package.sh        # optional: build a shareable DMG
```

## Why it has its own login

The CLI stores its credentials under `~/.config/higgsfield` and rotates a
refresh token there. If the app used that same file, it and your terminal would
invalidate each other's session — refreshing from one side makes the other
side's token stale, and the CLI then deletes the credentials outright.

So the app runs the CLI with `HOME` pointed at a private folder per account,
`~/Library/Application Support/HiggsfieldUsage/accounts/<id>`, giving each
account an independent session, and runs one CLI command per account at a time
for the same reason. Signing in on the command line and signing in here are
separate, and neither disturbs the other.

## Tests

Core logic (parsing, history dedupe, net spend and runway metrics, accounts and
migration, snapshot IO) is a SwiftPM library:

```bash
swift test
```

## Accounts

Click the account chip at the top of the panel to switch accounts, add one
(**Add account** runs the browser sign-in for whoever is logged in to
higgsfield.ai in that browser — switch there first), or sign one out. Each
account has its own CLI session and history, so they never sign each other out.
Adding an account that is already connected just refreshes its session.

## Configuration

Gear icon in the panel → Settings: language (EN/DE), refresh interval
(1–15 min), low-credit warning threshold, launch at login.

- Config: `~/.higgsfield-usage-widget/config.json`
- Accounts: `~/.higgsfield-usage-widget/accounts.json`
- History per account: `~/.higgsfield-usage-widget/accounts/<id>/`
  (`transactions.json`, `balance-history.json`), accumulated across refreshes so
  per-model stats reach further back than the API's transaction page
- CLI session per account: `~/Library/Application Support/HiggsfieldUsage/accounts/<id>/`

Upgrading from 1.x moves the existing session and history into the first
account automatically; no new sign-in is needed.

Below the warning threshold the ring turns red and the menu bar glyph gets a
dot. The menu bar item itself never uses colour: macOS 26 hides status items
that do.

## Project layout

```
main.swift, MenuBarController.swift, Session.swift,
Panel.swift, CLI.swift, AppSupport.swift, Store.swift        menu bar app
UI/                                                         SwiftUI views and Higgsfield theme
Fonts/                                                      Inter, IBM Plex Mono (OFL)
HiggsfieldWidget.swift                                      WidgetKit extension
Sources/HiggsfieldUsageCore/                                testable core logic
build.sh / install.sh / package.sh                          build & distribution
```

## Notes

Unofficial and not affiliated with Higgsfield. The glyph used for the menu bar
and app icon is their trademark, included here to identify the service the app
reports on. Read-only: the app never writes to your Higgsfield account.

MIT — see [LICENSE](LICENSE).
