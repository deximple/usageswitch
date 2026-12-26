# Changelog

## 2.6.5 — Claude and Antigravity usage read again

**Claude usage reads again around New Year.** Claude Code adds the year to a
reset time that falls in another year, as in `resets Jan 1, 2027 at 3pm`.
UsageSwitch didn't know that form, so in the last week of December an account
with a reset in January couldn't be read and said "this Claude version may need
a UsageSwitch update". It now reads the year.

- A reset time UsageSwitch can't read no longer hides the whole account. The
  limit stays, with **—** in place of its reset time. So does a limit Claude
  prints without a reset time.
- A limit that went past 100% used is shown as used up instead of hiding the
  account.
- A reset date printed without a year is taken as the nearest such date. On New
  Year's Day, one from the day before could be shown as almost a year away.

**Antigravity usage reads again.** `agy usage --json` sometimes reports slightly
more than the whole of a limit as left. UsageSwitch took that for a changed
format and dropped every Antigravity limit. It now reads it as 100% left.

## 2.6.4 — Antigravity `agy usage --json`, OpenCode 2, Grok CLI 2.x, and honest Claude CLI sign-out

**Antigravity reads through `agy usage --json` with no direct Google API calls.**
- UsageSwitch now runs the installed `agy usage --json` command (`agy` 1.5.22+)
  from a temporary folder with auto-update disabled and stdin closed, and no
  longer reads Antigravity Keychain items or token files or contacts
  `oauth2.googleapis.com` / `cloudcode-pa.googleapis.com` directly.
- Older `agy` versions that lack `usage --json` still fall back to reading
  `/usage` in a hidden terminal from your home folder without answering prompts.
- Antigravity's connection disclosure was updated (`antigravity.v3`), so
  existing Antigravity connections stay off until re-enabled under the new
  wording.

**OpenCode 2 and Grok CLI 2.x compatibility.**
- **OpenCode Go** now opens OpenCode 2's `opencode.db` strictly read-only to
  read an active `opencode.ai` Console sign-in (sending its workspace as
  `x-opencode-org-id`) or stored `opencode-go` / `opencode` key, falling back
  to OpenCode 1's `auth.json` when no database credential is present. It rejects
  foreign Console servers and never writes to `opencode.db` or refreshes tokens.
- **Grok** now detects Grok CLI 2.x Cursor OIDC sign-ins (`cursor::session` /
  `https://cursor.com`) in `~/.grok/auth.json` (or `$GROK_HOME/auth.json`),
  never sends those tokens to xAI, and runs `grok usage --json` from a temporary
  folder with `XAI_API_KEY` unset. Grok 1.x `https://auth.x.ai` sign-ins
  continue using `cli-chat-proxy.grok.com`.
- Both OpenCode Go (`opencode.v2`) and Grok (`grok.v2`) updated their connection
  disclosures so existing grants stay off until re-confirmed.

**Honest Claude CLI sign-out, Copilot zero-use guard, and refreshed model catalog.**
- When the default `claude` CLI is signed out (`loggedIn: false`), its row now
  reports a missing sign-in instead of "not reporting", and its **Details**
  offers **Sign In in Terminal** (`env -u CLAUDE_CONFIG_DIR claude auth login`),
  **Copy Command**, and **Refresh**. Unlinked saved Claude accounts also show
  their unlinked status consistently in **Details**.
- **GitHub Copilot** now skips contradictory quota snapshots that report 100%
  remaining alongside positive overage (such as token-based billing seats),
  showing a not-reporting state instead of a fake 0% used bar.
- Refreshed the bundled `model-tf` catalog snapshot (`2026-12-19`, including
  recent models such as GPT-6.2 Sol and GPT-6.3 Astra) while preserving
  historical model pricing so local API spend estimates for older models stay
  intact.

## 2.6.3 — quieter held limits, consistent Guide and menu bar, live Details

**Held limits stay quiet.** When a longer limit such as a weekly cap is already
at 0% left, shorter limits it blocks (such as a session limit) can no longer be
drawn on. Those blocked rows and the Guide's run-out forecasts now stop warning
that the shorter limit may run out before its reset, matching their verdict and
accessibility summary.

**The Guide folds duplicate Claude CLI readings and reads one snapshot.** When
the default `claude` CLI is confirmed as a saved Claude account that already has
its own linked profile reading, the Guide now follows the same folded list as
the main usage list, alerts, and menu bar choices — without dropping a live
default CLI login from suggestions if the saved Desktop session has expired, and
still showing the confirmed CLI account's limits in the Guide's Claude CLI row.
Each Guide render evaluates eligibility, suggestions, and run-out forecasts from
one shared pass.

**Steadier pace and fresher menu bar and Details.**
- While a refresh is in progress, each provider's measured pace updates as soon
  as that provider finishes instead of disappearing until slower providers
  complete; failed reads and login changes still clear prior pace.
- When menu bar usage is on, the menu bar re-checks its shown reading every 30
  seconds so expired readings clear promptly even between completed refreshes.
- **Details** now refreshes on a 30-second clock so reset countdowns and
  last-known ages stay current while the window stays open, and Antigravity's
  collection method now reads `agy /usage · HTTPS`.

## 2.6.2 — Antigravity usage reads again

**Antigravity usage reads again.** Antigravity CLI 1.5.27 can start with a
notice under its banner, for example that the model you picked is no longer
available. UsageSwitch took the notice's marks for a menu selection, so it typed
`/usage` but never pressed Enter, and the Antigravity row could say "this
Antigravity version may need a UsageSwitch update". It now reads past such a
notice. It still holds back Enter when the menu's selection isn't `/usage` or
agy asks whether to trust the folder.

## 2.6.1 — the menu stays under the menu bar, signing in again from Details, and Grok Build

**The menu stays under the menu bar.** Switching from the Usage tab to a shorter
tab no longer leaves the menu's panel hanging in the air below the menu bar. The
panel is as tall as the tab it shows and hangs from the menu bar, on every tab
and when it is opened again.

**Sign a tool in again from its details.** When a tool's sign-in has expired or
was not accepted, its **Details** shows the tool's own sign-in command with
**Sign In in Terminal**, **Copy Command** and **Refresh**. **Sign In in
Terminal** opens Terminal and runs that command there; UsageSwitch reads nothing
it prints, and reads usage again if you come back within ten minutes. Codex
accounts are still signed in from the Codex tab.

- A saved Claude account whose linked CLI profile is signed out has the same
  button in its **Details**.
- For Grok Build (Cursor), the details add which sign-in to pick: the browser
  sign-in lasts about 60 days, an API-key sign-in about an hour.
- The command runs from a small script that only you can run and that deletes
  itself as Terminal starts it. PRIVACY.md describes it.

**A switch shows one line.** While a switch runs, the window shows the step it
is at on one line; **Steps** opens the whole list.

- UsageSwitch still never force-quits Claude on its own. If Claude hasn't quit
  10 seconds after UsageSwitch asks it to, **Force Quit Claude…** appears, and
  that choice is yours: anything unsaved in Claude is lost and running Code
  sessions end. The
  sign-in of a Claude that was force quit isn't saved again. If part of Claude
  is still running after the force quit, the switch stops without changing the
  sign-in.
- The command line's progress output (`--cli`) gains the lines
  `Waiting for Claude to quit (N s)` and `Claude has quit`.

**Cursor is now Grok Build.** The tool is listed as **Grok Build (Cursor)**, and
as **Grok Build** where a tool's line in the menu has no room for the whole name
beside its word. Its sign-in (`cursor-agent`), its dashboard and its **Cursor
Models** limit keep Cursor's name, and your settings for it carry over.

## 2.6.0 — a menu to read at a glance, bars colored by what's left, and a guide to reading them

**The menu's usage list is redrawn on one grid.** Each limit is one row — its
name, a bar, the share left, the time until it resets — and every bar starts and
ends at the same place. The two number columns are named once at the top:
**Left** and **Resets**. An account is one line above its rows: a blue dot when
it is the sign-in in use, its name, and, only when there is something to do or
to know, one word at the end of the line — **Sign-in required**, **Not
connected**, **API billing**, or a short run-out outlook such as
`↘ Weekly out in ~2d 4h`. Clicking the line opens that account's details. A tool
with a single account has no account line; the tool's own line does that job.

- A reset time is drawn clearer and bolder the nearer the reset is — by
  brightness and weight, not by color. A used-up limit's reset time stays clear
  however far off, unless a longer limit over it is used up too.
- Saved Claude accounts that have no linked CLI profile, aren't in use and need
  nothing done fold into one line, such as **2 accounts not connected ›**, which
  opens the Claude tab. A single such account stays on the list as **Not
  connected**.
- An account shows three limits, plus any pinned limit and any limit with a
  run-out outlook; when only one would be left out, all are shown. **More limits
  (2) ›** opens the account's details.
- Limits stand in one order, whatever order the tool reports them in: plan-wide
  limits first, then limits for particular models, the shorter one first.
- The line under the list shows **● In use** when the list has a dot, then when
  the list was read and the refresh button. **Guide ›** moved to the menu's
  bottom row.
- The menu's usage list no longer shows the email line, the plan, the
  **Details** button, Codex limit resets, the API balance line or the time of
  the next update. An account with no display name is still called by its masked
  email. All of these are still in the main window; emails and plans are also in
  the Claude and Codex tabs, and limit resets in the details window.

**Bars show how much is left by their color.** A bar is green while there is
room, amber from your warning level, red from 10 % left (5 % when your warning
level is 90 % used), and empty once the limit is used up. Each level also has
its own mark beside the number — a warning triangle, an exclamation octagon, a
"no" ring — and its own VoiceOver name, so the level never depends on color
alone. Tool logo colors are no longer used for bars. Light and dark mode use the
same amber and red and nearly the same green; in light mode a darker outline
keeps the bar distinct. Bars have a slightly raised look, drawn flat with Reduce
Transparency or Increase Contrast.

- Fixed: in light mode, the amber of a warning and the red of a used-up limit
  looked alike with green-weak color vision.
- Fixed: of two rows showing `20%`, one could carry the warning mark and the
  other not, and a row showing `0%` could be drawn as a warning rather than as
  used up. The level now follows the number the row shows.
- A limit that is recovering keeps its level until it is 2 points clear of the
  line, so a bar doesn't flicker between levels at the boundary.

**Alerts, the Guide and suggestions go by the number you see.** The warning
alert, the Guide's attention line and the suggestions now judge the warning
level and "used up" by the percent the row shows, as the bar does. An alert
comes on the read where the bar reaches the warning level — up to half a point
earlier than before — and a limit shown as `0%` counts as used up everywhere. A
recovering limit stays in the Guide's attention line for as long as its bar
keeps its warning color.

**Quieter account lines in the main window and the tabs.** The locks and the
`CLI` and `App` badges are gone. An account's line carries a word only when
there is something to say, such as **In use**, **In use · CLI**, **In use ·
App**, **Sign-in required**, **Sign in again**, **Damaged**, or for Codex
**Open** and **Signed out**. An account that is simply ready has no word; its
button already says so.

- **The default Claude CLI joins its account.** When you have saved Claude
  accounts, UsageSwitch asks the default `claude` CLI who it is signed in as
  (`claude auth status --json`, before its limits are read and, when the answer
  names a saved account, again after). When the organization ID and the email
  both match the same saved account both times, that account's row stands for
  the default CLI too: there is no separate **CLI sign-in** row, the row carries
  the CLI's limits where the account has no reading of its own, and with more
  than one Claude row it says **In use · CLI**. The answer is compared in memory
  and never stored, and with no saved account the command isn't run.
  `PRIVACY.md` has the details.
- Grok, Gemini, Devin, OpenCode and GitHub Copilot show their app's icon when
  the app is installed, as Claude, Codex, Cursor and Antigravity already did.
- When a reading changes while the list is on screen, its bar moves to the new
  value and the level mark fades with it; the number changes at once. Opening
  the menu or changing tabs animates nothing, and Reduce Motion is respected.
- A note that was repeated under every account without limits is shown once,
  under that tool's accounts. The empty list, when no tool is found, says why
  and what to do.
- Notes, banners and Guide lines no longer break just before a middle dot or a
  dash.

**How to read the list.** The first time you open the menu, five steps point at
an example list — one row, the colors, the reset time, the account's line, the
tabs — and say what each part means. **Skip** ends it, and once it has ended it
doesn't come back. **⚙︎ › How to read the list** in the menu shows the same
things on one page, adds the marks for "no current value" and for the pinned
limit, and can start the steps again. Return, → and Space go on, ← goes back and
Esc skips. The steps use example values, marked **Example**, never your own.

**Fixed.** In the main window and the details window, a limit that had just
reached 100 % showed "may run out within a minute" under a row that already
read `0%`.

**Behind the scenes:**
- What the usage list shows — which accounts get a line, which word, which
  limits and in what order — is decided in the core library as plain values
  (`UsageBoard`, `UsageGlance`, `UsageBoardRow`), with tests, and the views only
  draw them.
- `DESIGN.md` and a new `design-persona.md` record the rules the screens follow;
  motion has its own rules and a `--motion-scale` launch option for looking at
  it frame by frame.

## 2.5.1 — steadier Claude outlooks, clearer reasons for failed reads, and the rest of the 2.5.0 audit

**Claude's run-out outlook no longer starts over.** Claude's reset time moves by
a fraction of a second between answers, and its usage text cuts the time to the
minute, so the same weekly reset could read "7:59am" on one read and "8am" on
the next. The pace estimate behind "may run out before its reset at this pace"
took that for a new limit period and started again. Where the structured values
in the same answer list a limit, UsageSwitch now takes that limit's percentage
and reset time from them and rounds the reset to the nearest minute. A limit
they don't list, and a Claude CLI that sends no structured values, is read from
the text as before.

**A changed format is no longer shown as no usage.** When Grok, Devin, OpenCode,
Copilot or Claude still reports usage but under names or kinds this version
doesn't know, the row says "Couldn't read usage — this … version may need a
UsageSwitch update" instead of "Not reporting usage".

**Reads after waking from sleep.** A read that gets no answer right after the
Mac wakes — the network is often not back yet — is tried again after about 30
seconds, then a minute after that, then two minutes after that, instead of
staying failed until the next five-minute read. This applies for ten minutes
after waking, with at most three early re-reads per wake. A rate limit, an
expired or rejected sign-in, a missing command-line tool and a connection that
is turned off are answers and don't cause an early re-read.

**Reasons that say what happened.**
- Cursor: an HTTP 429 shows "Rate limited — try again later", not "Couldn't
  reach the service". When `cursor-agent status` times out while renewing the
  sign-in, the row says "Timed out reading usage" instead of "Sign-in expired".
- A command-line tool that is installed but can't be started says "Command-line
  tool couldn't start" instead of "Command-line tool not found" (Claude, Claude
  profiles and Codex). A failed Devin version check keeps its own reason — a
  timeout, a tool that couldn't start, a refused read or a changed format.
- While their first reading is being read, a registered Codex home and a saved
  Claude account linked to a CLI profile show "Refreshing…", not "Not reporting
  usage".
- Codex limit resets kept from a failed reading, or from one older than ten
  minutes, end with the reading's age ("· updated 12m ago"), and VoiceOver
  reads "Last known value".
- A refusal with a stated reason — the process list can't be read, Claude is
  running while a switch record would be set aside, a LaunchAgent can't be
  checked or paused — shows that reason alone, without the "Couldn't swap the
  sign-in" or "File operation failed" lead-in. The `--cli` JSON codes are
  unchanged.

**API budgets.**
- The amount field accepts "12,50", "$20" and "1,000.50". A value that can't be
  saved says why and turns the save button off, and a saved amount reads back
  as "20", not "20.0".
- An Anthropic budget starts as a monthly quota that resets on day 1 — the kind
  the billing read can be compared with. A prepaid balance can still be chosen,
  and saved budgets are kept.
- A prepaid balance can be saved only once today's spend is known, so today's
  spend is no longer taken off it twice.
- The amount left is no longer overstated when a Codex home that uses an API
  key is added later, when the app was off for more than two weeks, or when the
  first pass over the logs was still unfinished as the day changed. Until the
  logs cover the budget's period, no amount is shown.
- The "API balance" line under a nearly used-up Claude subscription counts
  Anthropic's billing read, as the API tab does.
- When the saved keys can't be listed from the Keychain, the API tab says
  "Couldn't read the saved API keys from the Keychain." until the list can be
  read, and doesn't suggest registering a billing key meanwhile.
- Spend estimates and the Guide's **Why this suggestion** list show the date of
  the built-in model prices and rankings.

**The Guide.**
- Warnings name the provider ("Codex · Personal — …"), so two accounts with the
  same name can't be confused.
- When the only tool with a current reading is one the Guide can't rank
  (Antigravity), it no longer says "Nothing fits this mode and task right now."
- The Guide's dot stays off when the top suggestion is the Codex account and
  model already in use, also while a saved Claude account is signed in to
  Claude Desktop.
- A Claude message is no longer counted twice when a log that has gone quiet is
  read only part of the way in one pass.
- The task slider saves changes made with the arrow keys or VoiceOver.

**Contrast, VoiceOver and the keyboard.**
- Quiet buttons keep at least 4.5:1 contrast for their label, and the markers
  for the current account — the chip's dot, the row's checkmark, the name in
  the header — at least 3:1, in light and dark and with every accent color.
- The active environment badge has a dot before its text. A confirmed sign-in
  is a filled open lock and a saved one an outlined open lock, so they differ
  by shape, not only by color.
- The Usage list's title and its provider headings are VoiceOver headings.
  VoiceOver announces a success or error banner, once even when the menu and
  the window both show it. **⌘R** refreshes the Usage tab, and a pinned limit
  shows a pin before its name and reads "Pinned".

**Switching, Codex and `--cli`.**
- Checking a switched account no longer ends early or waits far too long when
  the Mac's clock changes during the check.
- If cleanup fails after a switch was verified, Claude's relaunch helpers are
  turned back on right away instead of staying off.
- When Claude's log names no account, UsageSwitch no longer re-reads the whole
  log on every status check.
- Signing in to the standard Codex account runs Codex without `CODEX_HOME`, so
  it works before `~/.codex` exists.
- When the process list can't be read, UsageSwitch refuses to open a Codex
  window (it could start a second one on the same account) or to sign an
  account in again (an open window would keep the old sign-in).
- A Codex CLI that other users could rewrite is not run for usage, on the
  bundled-path fallback too.
- `--cli` commands no longer die when the program reading their output exits
  (`… | head -1`).
- Right after launch, usage is read once instead of twice, unless a connected
  Claude profile needs the second read.
- The last line of a vendor tool's output is no longer lost when the tool exits
  at the same moment, and Antigravity's usage screen is read in a child process
  that doesn't inherit UsageSwitch's open files.

**Updates.** From this version on, UsageSwitch accepts the update feed only when
its signature verifies against the key built into the app, and checks an
update's signature before unpacking it. The feed has been signed since 2.5.0.
An update that restarts the app now waits for a running account switch, or a
Codex action other than a sign-in, to finish, then installs.

**The app itself.**
- While the main window is minimized or UsageSwitch is hidden, and no other
  window or the menu is showing, account status is checked every 30 seconds
  instead of every 6.
- Turning off a usage connection while a read is running no longer leaves a
  sign-in token from that read in memory.
- Deleting learning data no longer lets a log read that starts at the same
  moment write its progress back.
- Wording was polished in all five languages, and twelve strings the app no
  longer used were removed.

**Behind the scenes:**
- `scripts/bundle.sh` no longer has a signing identity in the repository: it
  uses the one "Developer ID Application" certificate in the keychain, stops
  when there are several, and signs ad-hoc when there is none or with
  `SIGN_IDENTITY=-`. It stops when signing with a certificate fails, and checks
  that the app has both arm64 and x86_64 slices.
- `scripts/vendor-drift.sh` exits 3 when it compared nothing or couldn't compare
  the Codex protocol (treat it like 1 in a scheduled run), and reports Claude
  limits the app can't read from the structured values.
- `scripts/audit.sh` also fails on a write to UserDefaults or the Keychain that
  isn't on its allowlist, which mirrors what PRIVACY.md lists; `audit.sh` and
  `test.sh` write their evidence to the main checkout when run from a worktree.
- PRIVACY.md describes the order in which vendor tools are looked for and what
  a trusted executable is. The READMEs describe the re-reads after waking from
  sleep and Liquid Glass in the main window.

## 2.5.0 — a new icon, glass in the main window, and a full audit's fixes

**A new app icon.** The Dock and Finder icon now shows three account rows on a
warm paper tile, each with a remaining-usage meter; the current account is in
system blue. It no longer uses a vendor's color.

**Liquid Glass, used sparingly.** On macOS 26 and later, the action bar at the
bottom of the Claude and Codex tabs floats over the list as glass, and the main
window's secondary buttons outside that bar are glass capsules. Primary buttons
take the same capsule shape but stay opaque, as do cards, rows and the menu. On
macOS 15, or with **Reduce transparency** on, none of this applies and the
window stays flat.

**Buttons and status chips that stay readable.** A primary button keeps your
accent color's hue and shifts only its brightness, so its label has at least
4.5:1 contrast at rest and on hover — in every system accent color, graphite
included. Status chips now sit on a neutral background; a marker before the text
carries the color and the shape.

**Antigravity 1.5.9.** Antigravity 1.5.9 changed its usage screen, and Gemini
model limits stopped appearing. UsageSwitch reads the new screen ("Refreshes
in …") and confirms `/usage` in the new command menu only when that is the
selected row. A model group with a dot in its name keeps its own limits instead
of having them listed under the group above, a reading above 100% counts as a
failed read instead of "0% used", and an Antigravity reading older than nine
minutes is read again right away.

**Cursor asks for consent again.** When Cursor's stored sign-in has expired,
UsageSwitch runs `cursor-agent status` once so cursor-agent can renew its own
sign-in — something the earlier consent text didn't mention. The text now says
so, and the earlier consent no longer counts: **after updating, the Cursor
connection is off until you turn it on again** in **⚙︎ › Usage Connections**. A
sign-in that is still expired after that isn't retried on every read.

**API spend and budgets.**
- Anthropic billing admin keys are sent in the `x-api-key` header, as Anthropic's
  documentation requires.
- The "Actual spend, last 7 days" figure no longer counts only the current
  month's days during the first six days of a month.
- A read that fails temporarily is tried again on the next refresh instead of 30
  minutes later, and removing a billing key clears its figures at once.
- The time of the read follows the app's language, and shows the date when the
  reading is not from today.
- For Anthropic, a monthly budget that resets on day 1 is compared with the
  month's actual spend; for a balance, or a quota that resets on another day, a
  note says why no amount left is worked out. Google and xAI have no spend
  figure to count a budget against, so the budget field is hidden there; a saved
  value is kept.
- When a provider's API use started less than seven days ago, the estimated
  daily rate divides by the days since it started, not by seven, so a budget
  isn't shown lasting longer than it will.
- Deleting an API key asks first, naming the provider, the nickname and the
  key's last four characters. VoiceOver reads which key the **Reveal**, **Hide**
  and **Delete** buttons act on.
- The API tab's note is accurate: a regular key is never sent anywhere; a
  billing admin key goes only to its own vendor's billing endpoint.
- A budget amount far out of range no longer crashes the app.

**Usage, alerts and the Guide.**
- A saved Claude account linked to a CLI profile no longer repeats its usage
  warning each time the app starts, and it appears under its own name — not
  "Claude profile" — in **Menu Bar Usage** and in notifications. Usage
  notifications name the provider before the account ("Codex · Work").
- When the limit chosen for the menu bar can't be read, the bar shows no limit
  instead of another one — only the current Claude account's name, if that
  setting is on.
- The Guide no longer suggests an account it had just set aside as running out
  early: that verdict used to lapse for about ten minutes of every hour while
  the account kept draining. Claude's "Sonnet only" limit is applied to Sonnet.
- In the last minute before a reset, a limit's tooltip and VoiceOver reading say
  "Resets within a minute" instead of "Resets in now".
- Reopening a minimized or hidden window no longer leaves status checks running
  every six seconds, and closing one window while the other is minimized no
  longer removes the Dock icon.
- Copilot asks `gh` for the github.com token by name, so a GitHub Enterprise
  Server token can't be sent to github.com.
- A signed-out Codex account's lock points to the Codex tab, and the Codex plan
  reads "Pro Lite", not "Prolite".
- Wording was tightened in the Korean, Japanese, Spanish and Chinese
  translations.

**Switching and updates.** Copies of a Claude sign-in that UsageSwitch sets
aside are kept without Claude's token caches on two more paths: when an
interrupted switch is finished later, and when a damaged switch record is set
aside for manual recovery. Installing an update always asks first: Sparkle's
option to install updates automatically is gone. The update feed is now signed
as well, and the release script verifies it before publishing; this version
does not yet require that signature.

**`--cli usage`** adds `ageSeconds`, the age of the saved reading in seconds, to
its output, and the README examples print only readings whose `state` is `"ok"`.

**Behind the scenes:**
- `scripts/vendor-drift.sh` also checks two more strings read from Antigravity's
  screen, limits the Guide can't map to a model, and new fields in Claude's
  usage report.
- CI lints `Info.plist`, no longer lets a push cancel the weekly
  thread-sanitizer run, and builds and tests with the release toolchain in a
  second job that isn't required; Dependabot watches the Swift packages.
  `scripts/test.sh` works with newer Swift toolchains, which build one test
  bundle per test target.
- Closed detail windows are released, and a usage read can no longer start
  another vendor command while the app is quitting.
- The translated READMEs describe Copilot, real spend and billing keys, and
  PRIVACY.md lists reads it had missed, including Cursor's `cursor-agent status`.

## 2.4.0 — a Guide that shows its reasoning, bars in vendor colors, Codex limit resets

**The Guide says why.** Under the suggestion, a folded **Why this suggestion**
list shows up to four accounts it was weighed against — the limit in the way, the
share left and when it resets — and the accounts left out: at the warning level,
likely to run out before the reset, or needing a new reading. The headline names
the provider, so a Claude "Personal" and a Codex "Personal" can't be confused.
When no account has room, the Guide now says "No account has room right now." and
which limit frees up first, instead of going blank.

**The Guide looks ahead.** From each limit's average pace so far it lists the
accounts that may run out before their reset, soonest first. A limit about to
reset counts the share that would otherwise lapse unused, so 60% left three hours
before a weekly reset now ranks above 70% left for six more days. For the
suggested account it says how much a day lasts to the reset ("Spread evenly,
about 15% a day lasts to the reset"). These are estimates, and nothing is
projected before 15% of a limit's window has passed.

**Lighter options and other tools.** When an account is on course to run out and
its local logs show what it mostly ran in the last day, the Guide names a lighter
model or effort from the same maker — a direction, not a promised saving. When
nothing can be suggested, tools the Guide doesn't rank (Cursor, Devin, Copilot,
Antigravity) that still have room are listed, two at most. A used-up Codex
account that holds a limit reset is pointed out ("you could use one yourself"),
and so is a reset that expires within two days. The Guide still only reads:
nothing switches, signs in or uses a reset for you.

**Usage bars in each vendor's color.** Bars are filled with the vendor's logo
color — Claude's terracotta, blue for Gemini and Antigravity, black or white for
the rest — instead of the same gray everywhere. The warning and used-up colors
still take over, the state is still told by icon and accessibility label too, and
every fill keeps at least 3:1 contrast against both the window and the bar's track
in light and dark mode. A used-up bar no longer paints its track red.

**Tidier rows.** The reset time sits in a fixed column, so bars and percentages
line up; longer notes such as "may run out in …" move below the bar. **Details**
shows which provider, environment and plan a row belongs to, in the two-line
layout. Text is never smaller than 11 pt, and warning text is no longer orange or
red on a light background — the icon carries the color. In the menu, an
Antigravity model group's name gets a line of its own over its weekly and session
limits instead of being cut off ("Weekly · Claude A…"). The main window's name
column is wider, the Codex tab's two buttons stack when they don't fit side by
side, and the Spanish settings menu is no wider than the panel it opens from.

**Codex limit resets are shown.** When OpenAI grants a Codex account free limit
resets, its row now says how many it holds and when the first one expires
(“Limit resets: 2 · first expires in 18d 5h”). UsageSwitch only reads them; use a
reset in Codex itself. Claude Code's own limit resets are not shown — its `/usage`
output doesn't list them.

**Choose what the menu bar shows.** **⚙︎ › Menu Bar Usage** picks the limit the
menu bar title reports. **Automatic** keeps the old behavior: a pinned limit, else
the one with the least left that isn't used up.

**Behind the scenes:**
- `swift test` checks that menu and window labels fit their columns in all five
  languages, and `scripts/ui-snapshots.sh` compares offscreen renders before and
  after a change.
- `scripts/vendor-drift.sh` checks that the Claude and Codex CLIs on this Mac
  still answer in the shape UsageSwitch reads. It only reads; it never uses a
  reset or signs in.

## 2.3.2 — signed-out profiles and a tidier usage list

**A signed-out profile says so.** When a saved Claude account's CLI profile is
signed out, its row now says it needs a sign-in and **Details** offers the
`claude auth login` command for that profile. Claude Code 2.1.323 reports a
signed-out profile without its account fields, which UsageSwitch read as "this
Claude version may need a UsageSwitch update".

**Tools you turn off leave the list.** Turning a tool off in **⚙︎ › Usage
Connections** now removes its row from the usage list instead of leaving a
**Connect usage** placeholder; turn it on there to bring it back. A tool you
haven't turned on yet still shows **Connect usage**, now with **Hide** beside it
for a tool you don't use.

## 2.3.1 — clearer API-key messages

**Registering a key says what went wrong.** **Store key** now stays disabled
until both a nickname and a key are entered. Before, a blank nickname got past
the button and failed with "Key could not be stored." even though nothing was
wrong with the key or the Keychain. Failures are now told apart: an invalid
nickname or key, a Keychain write that failed, or authentication that was
cancelled or failed.

**Billing key wording matches what works.** OpenAI's cost endpoint accepts any
key with the usage-read scope, not only admin keys, so the API tab's hint and
the "not eligible" message now say: an admin key or one with usage-read
permission. The README says so too.

## 2.3.0 — new providers, real spend, and self-updates

**GitHub Copilot usage.** A new usage connection (off by default) reads your
GitHub Copilot quota when the GitHub CLI (`gh`) is installed and signed in. The
app borrows `gh`'s own sign-in for one read-only request to GitHub's Copilot
quota endpoint — the token is never stored. Because that endpoint is private,
a schema change shows "unavailable" instead of a guessed figure.

**Real spend for Anthropic and OpenAI.** Register a billing admin key in the
API tab and the vendor's own organization cost endpoint replaces local
estimates with actual figures — this month's spend and the last 7 days, with
the read's timestamp. One read-only billing query per vendor every 30 minutes;
a regular API key is still never sent anywhere. Keys are marked **Billing
admin** so they can't be mistaken for ordinary keys.

**Self-updates via Sparkle.** UsageSwitch now bundles Sparkle and, once a feed
is published, **⚙︎ › Check for Updates…** checks in place instead of opening
the browser. Automatic background checks stay off until you allow them in
Sparkle's one-time prompt; installing an update always asks first.

**Finishing a new sign-in.** Adding a Claude or Codex account now guides you
through the last step: return to the previous account if the new sign-in isn't
what you wanted, save the new account, or dismiss — instead of leaving you on
the other person's login.

**A failed read no longer erases a saved account's numbers.** When a saved Claude
account's linked CLI profile (or a Codex sign-in) can't be read — signed out, a
temporary refusal, a schema change — the row keeps the last successful reading,
greyed, with the time it was seen. A window whose reset already passed shows
"Reset since last read" instead of a number, and the value is dropped on the next
refresh. These greyed values are never used for suggestions, the menu bar title,
or alerts, and are kept in memory only — nothing is restored after a restart.

**Clearer way back in.** A saved Claude account whose CLI profile is signed out
now says so, and **Details** shows the exact `claude auth login` command for that
profile with a **Copy Command** button — UsageSwitch never signs in for you. The
expired saved-login lock icon now points at the Claude tab's Sign in again.

## 2.2.2 — last items from the 2026-11 audit

**Cursor refreshes itself.** An expired Cursor sign-in used to show "sign-in expired" until
you ran `cursor-agent status` yourself. Now the app runs it once — a live browser session
renews the stored token — and only reports expired when the session really is.

**Switching survives more bad luck:**
- If macOS can't list processes, the app now refuses a switch instead of guessing Claude is
  quit — and a switch interrupted at the worst moment retries the quit and rolls back under
  the lock.
- A rollback resumed after Claude rewrote a file swaps back the right copy instead of a
  stale one.
- Half-written snapshot and backup folders are cleaned up, generation numbering can't be
  fooled by a damaged manifest, and a switch installs exactly the files the snapshot
  recorded — verified by checksum.
- A commit that fails mid-finish is reported in the result instead of being silently
  dropped, and a failed launch reports how the rollback went.
- Deleting a Codex account while its helper processes are running is stopped first;
  when the process list can't be read it refuses rather than deleting under them.

**Everything the app runs is tighter:**
- Tools the app launches (usage readers, `codex login`) start in their own process group,
  so stopping one ends the whole tree — no leftover grandchildren.
- A `launchctl` call macOS wedges on can no longer hang a switch; it gives up after 10 s.
- Lock files are opened so a planted fake can neither hang the app nor pass as real.
- An executable that other software could overwrite (group/world-writable, wrong owner)
  is never run and never shown as installed.
- Antigravity's hidden terminal starts with the same minimal environment as the other
  readers instead of inheriting the app's.
- Quitting the app now ends every vendor command still running, not just a Codex sign-in.

## 2.2.1 — fixes 2.2.0 hanging at launch

- 2.2.0 used a full CPU core right after launch and kept growing in memory, and its menu
  never opened. The menu bar title was wrapped in a periodic timeline, which made macOS
  redraw the status item without end. The title is back to how 2.1.6 drew it.
- Everything else from 2.2.0 is unchanged.

## 2.2.0 — finishing the 2026-11 audit

**Breaking (command line):**
- `--cli remove` and `--cli codex remove` now require `--yes`. Without it they exit with
  code 3 and change nothing.

**Usage:**
- Command-line tools installed with npm, bun or Volta (for example `~/.npm-global/bin/codex`)
  now run when usage is read. Before, they couldn't find `node` and showed "Usage read was
  refused".
- "May run out in …" needs real evidence: at least 2 points over 10 minutes, or one jump of
  5 points. Before, a single 1-point step in Codex's whole-number percentages projected a run-out.
- Antigravity's hidden terminal is hardened: unusual control sequences can't crash it or make
  it press Enter in the wrong place, and a Keychain timeout no longer shows the previous
  account's numbers. Pins and warnings saved under the API's spelling of a limit keep matching.
- A Cursor percentage outside 0–100 is reported as a changed response instead of being
  clamped. An Antigravity limit of an unknown kind is shown instead of dropped.
- Turning a connection off removes its numbers from `usage-snapshot.json` at once.
- A linked Claude CLI profile is also checked against the saved account's email.

**Claude and Codex accounts:**
- A switch link opened while UsageSwitch is quit opens the confirmation once the app is ready.
  A link that can't be handled says so instead of disappearing.
- If `codex-accounts.json` can't be read, the Codex tab says so and hidden homes stay hidden.
- Removing a Codex account checks its folder before anything is logged out or moved to the
  Trash. An account whose folder is already gone can still be removed.
- Codex homes that were only found on this Mac (not added) are no longer read for the Guide.

**API tab:**
- The Standard/Strong vault setting is gone. Both behaved the same; adding, showing and
  deleting a key always asks for Touch ID or your password.
- A shown key hides itself after 60 seconds or when the window closes. A key whose details
  can't be read is listed so you can delete it.
- The daily rate counts the days the logs actually cover. Anthropic, Google and xAI say their
  spend can't be estimated from local logs.

**Everyday polish:**
- No more "80% left remaining", "Next update in now" or "≈1 days left". A limit at 99.5% or
  more shows as used up, and a run-out under a minute says so.
- Account names can't contain invisible or direction-changing characters (emoji such as 👩‍💻
  still work).
- With no window or menu open, status is checked every 30 seconds instead of every 6.
- The Guide no longer writes daily observation files that nothing read, and a damaged
  learning salt resets the learning data instead of turning learning off.
- Cursor's API address can no longer be changed through an environment variable.

**Behind the scenes:**
- New tests for the network guard, every crash point of a real switch, CLI exit codes and the
  1 MiB response limit. CI adds a weekly ThreadSanitizer run, a universal release build,
  per-file coverage floors, Dependabot and actions pinned to commits.
- `scripts/audit.sh` checks all sources for writes outside the store guard, plus more secret
  patterns.
- PRIVACY.md and the READMEs now list every file UsageSwitch writes and every value it reads.

## 2.1.6 — no more constant redrawing, safer rare switch failures

- With the main window open, CPU use no longer climbs after each usage refresh. The refresh
  button's spinning animation never stopped, so the window was redrawn every frame (about
  14 seconds of CPU per minute after a few refreshes on the owner Mac). The button now
  shows a small progress indicator while a read runs.
- Switching Claude accounts is safer in rare failure cases:
  - If UsageSwitch stops right after replacing Claude's files, a sign-in that wasn't saved
    is still kept in `displaced/`.
  - If Claude's cookie database can't be read, it is treated as unknown, never as signed
    out: a switch keeps it aside, and saving a new sign-in is refused.
  - A damaged switch record now stops a switch before Claude is quit. Before, Claude was
    quit and left off on every attempt.
- A damaged switch record can be set aside, with the button under its warning in the main
  window or with `UsageSwitch --cli recover --set-aside --yes`. The record and the files it
  kept move to `displaced/journal-<date>`; nothing is deleted.

## 2.1.5 — lighter, quieter, and more accurate

- Claude account switching and saving work with a Japanese, Buddhist, ROC, Persian or
  Islamic system calendar. Before, they timed out and rolled back, or skipped the
  20-second check after Claude started.
- Much less background work. LaunchAgents and Claude's log are read again only when they
  change, at most 64 KiB is read from each file a LaunchAgent points to, and status checks
  never overlap.
- Usage reads start the Claude and Codex CLIs in one fixed, empty folder (`cli-workdir/` in
  the app's store). Before, every read left a new folder in `~/.claude/projects` (and in a
  linked profile's `projects` folder). To remove the ones earlier versions left, run this
  once; it deletes only folders that are empty:

  ```bash
  find ~/.claude/projects -mindepth 1 -maxdepth 2 -type d -path '*-T-usageswitch-claude-*' -empty -delete
  ```

  For a linked Claude CLI profile, run it again with that profile's `projects` folder.
- Each Connect dialog now says what is read, what is run and which hosts are contacted.
  Antigravity's and Gemini's dialogs now describe what happens on every refresh, so **those
  two connections ask to be allowed once more** after the update.
- The Guide and the API tab get their first usage-log reading right after launch, instead of
  about 10 minutes later.
- A usage warning is not repeated after a failed read, a restart, or "Flush learning data".
  A new limit period or another account still warns. Warned limits are kept in
  `usage-alerts.json` as opaque keys with their reset times.
- The usage-log reader catches up faster: it reads API-key accounts' logs and the newest
  files first, with a larger budget. `log-cursors.json` no longer grows without limit. While
  logs are still being read, the API tab says so instead of showing a partial spend as
  complete.

## 2.1.4 — clearer sign-in messages

- Rejected sign-ins (Cursor, Gemini, Grok, Antigravity's quota API, Devin, OpenCode Go)
  now say "Sign-in not accepted — run <command> once in Terminal" instead of
  "Usage read was refused".
- Sign-in hints use each tool's own login command: `claude auth login`, `codex login`,
  `cursor-agent login`, `grok login`, `gemini`, `agy`, `devin auth login`,
  `opencode auth login`.
- The main window shows full limit names such as "Monthly · Cursor Models".
- The README is rewritten in five languages with screenshots and a demo.

## 2.1.3 — Cursor sign-in guidance, corrected

- 2.1.2's `cursor-agent status` renewal is removed. On the owner Mac it never renewed an
  expired cursor-agent token, so it only ran a process every 10 minutes for nothing.
- An expired Cursor sign-in again says `cursor-agent login`. A browser `cursor-agent login`
  session lasts about 60 days; an API-key sign-in lasts about an hour.
- Cursor's Connect dialog keeps its own text, which says what Cursor reads and sends.

## 2.1.2 — Cursor stays readable

- When the cursor-agent sign-in has expired, UsageSwitch runs `cursor-agent status` at most
  every 10 minutes so cursor-agent renews its own sign-in, then reads Cursor usage. This
  happens only after Cursor was turned on with the dialog that says so; UsageSwitch never
  refreshes or stores the token itself.
- The expired-sign-in hint for Cursor now says `cursor-agent status`.
- Antigravity terminal tests run serially with more headroom.

## 2.1.1 — per-account usage, Suggestion and the API tab

**Usage, per account:**
- Saved Claude accounts can show their own usage: in Details, connect a Claude CLI profile
  you signed in to yourself (off by default). The profile's identity and sign-in are checked
  before and after every read; disconnecting removes the reading. "Not linked to CLI quota"
  appears only on saved accounts without a profile.
- Codex readings are attributed to the account that answered; a reading that names another
  account is dropped.
- Antigravity is a new provider: the hidden `agy /usage` screen, with the read-only quota API
  as fallback. Gemini is listed only for the official Google Gemini CLI.
- Cursor windows use the dashboard's pool names (Cursor Models, Other Models) next to the
  monthly included total; existing Auto/API pins keep working.
- Gemini can exchange its stored refresh token for an access token kept only in memory, when
  its Connect dialog allowed it; nothing is written back.
- An expired sign-in (Gemini, Grok, Antigravity, Cursor) names the CLI command to run; a
  missing sign-in names the provider to sign in to; a rejected one reads as refused.
- Status and usage no longer stall when a folder such as `~/Documents` hangs; a stuck refresh
  restarts after 10 minutes.
- `--cli usage` account ids are opaque; emails stay masked.

**Suggestion and API tab:**
- Guide mode dial (power saving, balanced, focus, urgent) and task selector, ranked with a
  model catalog bundled in the app and never fetched at runtime.
- Learning data stays in the app's store with salted account keys only (no labels, emails or
  content), is archived and deleted after 180 days, and can be flushed in Settings.
- API tab: per-vendor budgets, spend estimated from local API-key logs (Codex subscription
  sessions excluded), and a Keychain key vault that asks for device-owner authentication.
  Keys are never sent anywhere.

**Fixes:**
- A Gemini account that Google no longer serves through the Gemini CLI (individual accounts
  moved to Antigravity) says so instead of "response changed".
- UI fixtures never write to the real store.
- Flaky Antigravity terminal tests fixed.

## 2.1.0 — environment-first usage, details and consent

**Quiet List:**
- The usage list is environment-first: detected installations and registered accounts
  only, never a fixed catalog — absent providers run no reads or jobs.
- Two-line identity rows (name, lock, CLI/App badge, plan/API tag, masked email) with a
  per-account Details window for full limits, resets, source and version.
- Compact list shows at most three trustworthy fresh windows per account; "More limits"
  opens the full set in Details.
- Saved Claude/Codex display names are editable in Details through the existing account
  registry — updates propagate without recollecting usage.
- Appearance: System / Light / Dark; five languages.

**Consent-gated optional providers (all off by default):**
- Grok, Gemini, Devin and OpenCode Go read a local sign-in only after explicit opt-in,
  then send bounded read-only HTTPS to a fixed allowlist. Experimental — private
  endpoints may change and live-account compatibility is unverified. Cursor keeps its
  own opt-in flag.

**Guide, pace, alerts:**
- The optional Guide offers at most one conservative next-account candidate.
- Pace marks a window draining fast enough to run dry before its reset.
- macOS notification when a window crosses the warn level; threshold is configurable.
- `--cli usage` prints the last read as JSON — reads only the persisted masked snapshot.

**CLI detection:**
- The caller's PATH order wins; npm, bun and Volta user directories are searched;
  discovery never executes a candidate.

**Refinement (unslop polish):**
- Consistent spacing scale, aligned provider headings and a neutral secondary
  Details action in the compact list.

**Accessibility and fixes:**
- Account-scoped accessibility labels on every Details and More-limits control.
- Gemini model/input/output limits are labelled distinctly in compact rows.

## 2.0.0 — usage

**Usage tab (new first tab):**
- One view for every account's usage: a Priority list (Pinned, Running Out, Used Up) and
  All Usage, one card per account with a bar per window.
- Right-click any row to pin it to Priority; pins are saved.
- The menu bar can show the most constrained window (e.g. "Weekly 75%") — ⚙︎ › Show Usage in Menu Bar.
- Refreshes every 5 minutes, on demand, and right after a window resets.

**Channels (all read-only, all through the vendors' own tools):**
- Claude Code: the `claude` CLI's `/usage`, for the default CLI sign-in. Nothing is read when the
  machine has managed Claude settings.
- Codex: `codex app-server` per listed ChatGPT sign-in (API-key accounts don't report usage).
- Cursor: opt-in only (⚙︎ › Cursor Usage…). Reads Cursor's sign-in and calls Cursor's API once per
  refresh; the token is never saved.
- Usage is display-only: nothing switches, launches or signs out because of a limit.

## 1.5.0 — first public release

**Claude tab:**
- Save each account's Claude Desktop sign-in once, then switch between them.
- Each switch is journaled, verified in Claude's log and rolled back on failure.
- Running Code sessions are detected before a switch, and UsageSwitch asks first.
- Auto-relaunch LaunchAgents are paused during a switch and restored afterwards.

**Codex tab:**
- One Codex home per account, each opened in its own window.
- Add, sign in again, rename and remove accounts. Sign-in always goes through Codex's own CLI.
- Existing Codex homes found on this Mac are suggested, never used until you add them.

**Everywhere:**
- Account names you can edit; masked emails, revealed by click or by a setting.
- Settings menu (⚙︎) with:
  - language: English, 한국어, 简体中文, 日本語, Español;
  - Open at Login;
  - menu bar title options;
  - Check for Updates….
- JSON command-line interface and a `usageswitch://switch` link.
- Universal app (Apple silicon and Intel), signed with a Developer ID and notarized by Apple.
- Finds Claude and Codex in `/Applications` or `~/Applications`.
