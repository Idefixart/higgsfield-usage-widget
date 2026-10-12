# Higgsfield Usage — Redesign and Multi-Account

**Date:** 2026-10-12
**Status:** Approved
**Builds on:** `2026-07-28-higgsfield-usage-widget-design.md`

## Goal

Rebuild the popover, settings and desktop widget in Higgsfield's own visual
language, drop the recent-generations list, and let one install track several
Higgsfield accounts with one-click switching and adding.

Already shipped before this spec (not part of it): the menu bar item no longer
disappears on low credits (macOS 26 hides status items that carry colour; the
warning is now a monochrome badge dot), and transactions decode the API's new
`{cursor, items}` envelope.

## Decisions taken with the user

| Topic | Decision |
|---|---|
| Accounts | Several stored, one active. Switching and adding live in the header account chip only — no second account list in the body. |
| Removed | The "Recent" list of individual generations, and the balance sparkline (the ring replaces it). Model spend stays. |
| Visual direction | Higgsfield CI: dark graphite, never pure black. Lime accents. |
| Hero | Credit ring alone, centred at the top. Nothing beside it. Stat tiles below. |
| Width | Narrow panel, about 300 pt. |
| Type | Inter (variable, includes the Display optical size) and IBM Plex Mono, embedded. |

## Visual system

Tokens taken from higgsfield.ai's shipped CSS (`--hf-color-*`, `--color-surface-*`).

| Token | Value | Use |
|---|---|---|
| `page` | `#131517` | Panel background |
| `surface` | `#1C1E20` | Cards, tiles, chips |
| `surfaceRaised` | `#23262A` | Bar tracks, dropdown |
| `surfaceHover` | `#2A2D32` | Hover and selected rows |
| `hairline` | white 10 % | Card borders |
| `hairlineStrong` | white 20 % | Focused / open chip |
| `divider` | white 5 % | Row separators |
| `textPrimary` | `#FFFFFF` | |
| `textSecondary` | `#898A8B` | Labels |
| `lime` | `#D1FE17` | Brand accent, ring, bars, selected pill |
| `onLime` | `#131517` | Text on lime |
| `danger` | `#FF5462` | Below warning threshold |
| `warning` | `#FFBE4C` | Runway under 7 days |

Radii: panel 18, cards 14, tiles 12, pills fully round. Type: Inter for UI
text, IBM Plex Mono Medium for every number. The panel is always dark,
regardless of the system appearance.

## Panel layout (top to bottom)

1. **Header** — account chip (lime initial avatar, account label, chevron),
   then round refresh and settings buttons. Refresh spins while loading.
2. **Ring** — 160 pt diameter, 11 pt stroke, centred, nothing beside it.
   Centre: credits in Plex Mono 32, below it "Credits · <Plan>". Stroke colour
   lime, or `danger` when credits are under the warning threshold. Fill
   fraction per *Metrics*. Animates on change; numbers use a numeric content
   transition.
3. **Tiles** — three equal tiles: Today, 7 days, Runway.
4. **Model spend** — label plus a 7D / 30D / All pill switch (selected pill
   lime), then the top 5 models as bars, net credits on the right.
   The coverage note stays for windows longer than the stored history.
5. **Footer** — "Updated n min ago" and Quit.

Setup cards (CLI missing, sign in, choose workspace) keep their behaviour and
render in the same visual system in place of sections 2–4 when they apply.

### Account chip menu

Opens in place under the chip, spring animation, on `surfaceRaised` with a
hairline:

- one row per account: avatar initial, label (email local part), plan, last
  known credits (danger colour when low), check mark on the active one; a small
  warning glyph when that account's last refresh failed
- divider
- "Add account" (lime)
- "Sign out <label>"
- a one-line hint under "Add account": the browser signs in whoever is logged
  in there, so pick the other Higgsfield account in the browser first.

## Panel window

A custom borderless `NSPanel` replaces `NSPopover`, because macOS 26 draws
popovers as glass and shifts the CI colours. Rounded 18 pt, `page` fill,
hairline border, shadow, no arrow. Anchored under the status item button's
window frame; falls back to the top-right of the main screen when that frame is
unusable. Closes on outside click, on Esc, and when the app resigns active.
It can become key so the pill switch and Esc work.

Opening the app from Finder or Spotlight while it runs
(`applicationShouldHandleReopen`) opens the panel — a fallback for whenever the
menu bar hides the item.

## Settings window

Same dark visual system. Same options as today: language, refresh interval,
warning threshold, launch at login. No account management here.

## Menu bar item

Template glyph plus the active account's credits, monochrome. Below the
threshold the glyph gets the badge dot. Never any colour.

## Metrics (Core, pure, tested)

Transactions carry `action` ∈ `spend`, `refund`, `grant`, `deduct`.

- **Consumption** of a transaction: `spend` and `deduct` count `|credits|`,
  `refund` counts `-credits`, `grant` counts nothing.
- **netSpend(since:)** — sum of consumption for transactions at or after the
  date, clamped at 0.
- **Today** — `netSpend(since: start of local day)`.
- **7 days** — `netSpend(since: now − 7 × 24 h)`.
- **Runway (days)** — `credits / dailyRate`, where
  `dailyRate = netSpend(last 7 days) / max(1, min(7, coverage days))`.
  `nil` when the rate is 0 (shown as "—"). Display: "<1 day", "~N days",
  "30+ days" above 30. Colour: danger under 3 days, warning under 7.
- **Ring reference** — balance right after the most recent `grant`:
  `credits + netSpend(since: lastGrant.date)`. With no grant in history, the
  maximum of the stored balance points and the current credits. With neither,
  the ring is full.
  **Fraction** — `credits / reference`, clamped to 0…1.
- **Model breakdown** becomes net: per model, credits = consumption,
  generations = spend count − refund count (clamped at 0); models with no net
  credits are dropped. Same window logic and tie-break as today.

## Accounts

### Model (Core)

```
Account   { id, email?, plan?, lastCredits?, lastUpdated?, lastError? }
Registry  { accounts: [Account], activeID: String? }
```

`Registry` is a value type with pure transitions: `adding`, `removing(id)`
(the active one falls to the first remaining account, or nil), `activating(id)`,
`updating(id, status:)`, `failing(id, message:)`, and
`existingAccount(email:excluding:)` for duplicate detection. The label shown in
the UI is the email's local part, else "Account n".

Persisted as `~/.higgsfield-usage-widget/accounts.json`.

### Storage per account

- CLI home: `~/Library/Application Support/HiggsfieldUsage/accounts/<id>/`
  (the CLI keeps `credentials.json` and the workspace `config.json` under it)
- History: `~/.higgsfield-usage-widget/accounts/<id>/transactions.json` and
  `balance-history.json`

`HiggsfieldCLI` takes the home directory as a parameter instead of using one
fixed path. History files take the account directory.

### Migration

On launch, if `accounts.json` does not exist and the legacy
`.../HiggsfieldUsage/cli-home` exists: create one account, move the legacy home
to its account directory, move the legacy `transactions.json` and
`balance-history.json` into its history directory, make it active. The email
fills in on the first successful status call. No new sign-in needed. Without a
legacy home the registry starts empty and the panel shows the sign-in card,
which creates the first account.

### Flows

- **Add account** — create a fresh id and home (no seeded workspace), run
  `auth login` there. On success the new account becomes active and refreshes.
  If it needs a workspace, the existing workspace card handles it. As soon as
  `account status` returns an email that another account already has, the new
  account is removed (directory deleted) and the existing one is activated with
  the message "Already connected". Cancelling or failing the login removes the
  fresh account again.
- **Switch** — set active, show that account's cached data immediately, then
  refresh it.
- **Sign out** — delete that account's CLI home and history, remove it from the
  registry. Signing out the last account leaves the sign-in card.
- **Session expired** — the sign-in card re-runs `auth login` in the same home.

### Refresh

Every interval: the active account gets status plus paged transactions (as
today); every other account gets `account status` only, for the chip menu.
Calls run per account, concurrently; each result updates only its own account.

## Widget

Same CI tokens, `surface` container background, fonts embedded in the
extension too.

- **Small** — "Higgsfield" and the account initial; credits in Plex Mono;
  "Runway ~N days".
- **Medium** — ring with credits on the left, top 3 models with bars on the
  right.

`CreditsSnapshot` gains optional `todaySpent`, `runwayDays`, `ringFraction`,
`accountLabel`; old snapshot files still decode.

## Fonts

`Inter[opsz,wght].ttf` (variable, Google Fonts / OFL) and
`IBMPlexMono-Regular.ttf` / `IBMPlexMono-Medium.ttf` (OFL), stored in
`Fonts/` with their licence files, copied into the app's and the extension's
`Resources/Fonts`, declared via `ATSApplicationFontsPath`, and additionally
registered with `CTFontManagerRegisterFontsForURL` at start-up. A missing font
falls back to the system font, never to a crash.

## Code layout

```
main.swift              entry point, AppDelegate (reopen → panel)
MenuBarController.swift status item, refresh orchestration, account flows
Panel.swift             NSPanel subclass, anchoring, dismissal
AppSupport.swift        login item, assets, l10n, config, CLI runner (home-aware)
Store.swift             observable state for active account + registry
UI/Theme.swift          tokens, fonts, number formatting
UI/PanelView.swift      shell and section order
UI/AccountChip.swift    chip and its menu
UI/CreditRing.swift     ring hero
UI/StatTiles.swift      Today / 7 days / Runway
UI/ModelSpend.swift     pill switch and bars
UI/SetupCards.swift     CLI, sign-in, workspace cards
UI/SettingsView.swift   settings window
Sources/HiggsfieldUsageCore/Metrics.swift   new
Sources/HiggsfieldUsageCore/Accounts.swift  new
```

`Views.swift` is replaced by the `UI/` files. `build.sh` compiles `UI/*.swift`
and copies `Fonts/`.

## Error handling

- A failing account shows "—" for its credits and a warning glyph in its menu
  row; the active one also keeps its existing error/setup cards.
- File writes stay atomic; a corrupt `accounts.json` is moved aside
  (`accounts.json.corrupt`) and the app starts with migration logic as if none
  existed, so a bad file never bricks the app.
- Every CLI failure for a non-active account is recorded on that account only.

## Testing

- Unit (SwiftPM): Metrics (consumption per action, today boundary, 7-day
  window, runway incl. zero rate and short coverage, ring reference with and
  without grants, clamping), net model breakdown, Registry transitions,
  duplicate detection, migration path planning, snapshot backward decoding.
- Manual, recorded with screenshots: panel in low and normal state, chip menu,
  add/switch/sign-out with two accounts, settings window, both widget sizes,
  menu bar item with and without badge.

## Out of scope

Aggregated view across accounts, notifications, per-account warning
thresholds, light theme for the panel.
