# Snag Companion: design

Date: 2026-12-20. Status: approved in conversation, written up for the builder.
Spans three repos: Snag (Chris221/Snag), the site (Chris221/addon-bugs) and a new app repo
(Chris221/SnagCompanion).

## Why

Snag catches Lua errors in Chris's addons and saves a report, but someone has to type `/snag`,
copy and paste it at bugs.chrissiena.com. Most players never do, so Chris hears about only a small
share of the errors. Chris runs five WoW clients himself, so that includes his own errors.

Snag Companion is a small Windows tray app, like the companion apps other WoW tools ship. It sends
Snag's saved reports to the site by itself. Mostly Chris will run it; it will also be offered as a
download on the site for anyone else, but **not until all four parts are done**. Until then the
download page is not linked from anywhere and only Chris (and friends he gives the link) install it.

Chris's setup steps are in [docs/companion-setup.md](../../companion-setup.md); do them (or check
they're done) before the step that needs each one.

Later (part 4, below) the same app installs and updates Chris's addons, including private ones he
shares with a friend or two. This document designs parts 1 to 3 (automatic reports) and records
what has been decided about part 4.

## Goals

- Reports reach the site without anyone pasting.
- Snag knows the app is there and stops asking players to `/snag` and paste. It only says the
  report goes out after the next logout or /reload.
- Snag keeps many more saved reports than 5.
- The app starts with Windows, sits in the tray, and updates itself.
- Signing in to the app with a bugs.chrissiena.com account is possible (and needed for part 4).

## Non-goals

- macOS or Linux builds, for now. Tauri builds each system's app on that system, so they would come
  later as extra jobs on Chris's Mac and Linux runners. Nothing in parts 1 to 3 should be
  Windows-only where it doesn't have to be (paths, the registry lookup sits behind one function).
- A code-signing certificate. The installer is unsigned for now; Windows SmartScreen will warn on
  first install. The app's self-updates are still signed (Tauri's own update key).
- Sending anything other than Snag reports. The app reads no other addon's data.
- Showing in game which reports the app has sent.
- Part 4 (the addon manager). Designed separately once parts 1 to 3 work.

## Anti-goals (a failure even if it works)

- The app slows the PC or the game. It must idle at next to no CPU and little memory.
- Reports leave the machine without the player knowing the app does that.
- Anything identifying leaves the machine. Snag already strips character and realm names. The app
  sends the report strings as they are and adds nothing, above all not the WTF account folder name
  (it is the Battle.net account name) and not the PC name or Windows user.

## Approaches considered

- **Tauri 2 (chosen).** Rust logic, HTML/JS window. Small installer, tiny idle footprint, official
  plugins for signed self-update (from an address we choose) and start at login. Cost: the file
  watching, uploads and installs are written in Rust, which Chris is new to. Chris picked it for
  being light and fast.
- **Electron.** All JavaScript, well-trodden updater, but a ~100 MB download and a whole browser
  engine running in the tray from boot. Too heavy for something that mostly waits for a file.
- **.NET (WPF/WinUI).** Small and native, but XAML is new to all of Chris's projects and
  self-update needs another library.

## Part 1: Snag

### More saved reports

- Snag keeps up to **50** saved reports (`MAX_RECENT`, today 5). The comment tying it to the site's
  paste limit moves to a new constant.
- The `/snag` copy box still shows only the newest **5** (the most the paste page takes at once), so
  pasting by hand works as today. Its text says so when more are saved ("Newest 5 of 23").
- The box's Clear removes only the reports it showed, so the older ones can be copied next *(changed 2026-12-25; it
  emptied all of them)*. `/snag clear` still empties all.

### Knowing the app is there

- The app installs a tiny helper addon, folder `SnagCompanion`, next to Snag in each client where
  Snag is installed (part 3 says how).
- The helper sets one global,
  `SnagCompanion = { app = "<app version>", seen = <unix time>, sending = true|false }`. `seen` is
  when the app last ran (the app rewrites that file while it runs). `sending` is false while the
  "Send automatically" switch is off or first run isn't finished. *(Call made after the builder
  check: without it, a player who turned sending off would get neither the app nor the `/snag` line.)*
- Snag is in **companion mode** when `SnagCompanion` exists, `sending` is true and `seen` is within
  the last **day** of `time()` (3 days until 2026-12-22). Otherwise it behaves exactly as today. The helper loads after
  Snag, so Snag checks at `PLAYER_LOGIN` (or when it first prints a line), not while it loads. So an app that was quit or
  uninstalled, or a helper left behind, never silences the `/snag` line for long.
- Snag must not refer to any file that may be missing. Missing files listed in a TOC become reported
  errors (the "Couldn't open" Drink bugs of 2026-12-20).

### What changes in companion mode

- The first-error chat line becomes:
  `[Snag] Drink hit an error. Snag Companion sends it after you log out or /reload.`
  Same limits as today: one line per bug, three per session, nothing in combat, `/snag quiet`
  turns it off.
- The player-report box (`/snag report`) says after Make report: "Saved. Snag Companion sends it
  after you log out or /reload." It still shows the copy box, so pasting by hand still works.
- `/snag addons` and `/snag help` show "Snag Companion <version>: on" or "not running (last seen
  <date>)".
- Nothing else changes: the report format, scrubbing, dev mode, the copy box and Details all stay.

### When the app isn't running (added 2026-12-22)

For players who have the app only (its helper is there): at login, when `seen` is more than a day old,
one chat line:

`[Snag] Snag Companion isn't running, so error reports and addon updates are waiting. Start it from the Start menu.`

- With sending turned off it names only addon updates.
- At most once a day for the whole account (`SnagDB.appLine` keeps when), none in combat (it comes
  after the fight), and `/snag quiet` turns it off. It doesn't count toward the three error lines.
- The uninstaller removes the helper, so the line stops with it.

## Part 2: The site

### Sending reports from the app

- New endpoint `POST /api/reports`, JSON body `{ "reports": ["!Snag:1:...", ...], "nickname": "..." }`,
  at most 5 reports a call. No CSRF or same-origin check (it is not a browser form). It answers
  JSON.
- Everything else matches the paste page: the same parser, the same allowed-addon list, the same
  duplicate check by the SHA-256 of each report string, the same nickname rule, the same per-network
  limits (10 an hour, 30 a day; a resent report is free), the same alerts, dev reports stored as
  tests.
- Signing in is optional. With an app token (below), reports of the token owner's own addons are
  never rate-limited, as for a signed-in browser today.
- Unlike the paste page, one bad report does not reject the others. The answer gives each report its
  own result: `stored` (with its receipt), `duplicate` (with the earlier receipt), `rejected` (with
  the reason: `unknown_addon` or `not_a_report`) or `rate_limited` (with `retry_after` seconds).

### App tokens (a second use of the API tokens)

- The site's tokens (today only for the MCP endpoint, table `ai_tokens`) gain a **kind**: `mcp`
  (today's) or `app`. An app token works only on the app's endpoints, an MCP token only on `/mcp`.
  Existing tokens become `mcp`.
- Both kinds show on the tokens page with their name, so Chris can see and revoke each one.
- The token's name is typed on the site's Allow page (prefilled "Snag Companion"), so the app never
  sends the PC name. *(Call made after the builder check.)*
- App tokens share today's 10-per-user limit with MCP tokens.

### Signing in from the app (device code)

- The app asks the site for a sign-in code (`POST /api/app/login`), gets a short code (e.g.
  `K7Q-4XM`) and a link, opens the link in the browser and shows the code.
- On the site page the signed-in user checks the code matches and clicks Allow. The site makes an
  `app` token.
- The app polls (`POST /api/app/login/poll`) every few seconds and receives the token once allowed.
  Codes expire after 10 minutes and work once.
- Signing out in the app revokes its token on the site.

### Hosting the app

- The site serves the installer at `/app/download` (a page with the current version and a download
  button) and the updater's manifest at `/app/latest.json`, with the installer files beside it.
- The app's release workflow (part 3) uploads a new version with an **upload token**: a third token
  kind, `upload`, made by Chris on the tokens page and stored as a repo secret. Only the admin can
  make one. It can only publish app versions for now; part 4 extends it to addons.
- Installers are stored under the site's `storage_dir` (deploys never delete it). The upload
  endpoint needs its own request-size limit above the site's usual cap.

### Approving app versions (Chris's call after the builder check)

- An uploaded version is a **draft**. Nothing installs it except copies with "Get test versions" on.
- An admin page lists the uploaded versions: draft, live, or old. **Make live** makes one the
  current version; there is exactly one at a time. The same button on an older version is a
  **roll back**.
- `/app/latest.json` describes the live version. `/app/latest.json?channel=test` describes the newest
  draft if it is newer than live, else live. Only a signed-in app with an admin's token gets the test
  channel.
- The app updates when the manifest's version differs from its own, not only when it is newer, so a
  roll back reaches every copy (the updater's version comparator set to "different", or its
  `allowDowngrades` option).
- `/app/download` always serves the live version.
- Part 4's addon uploads reuse the same draft / Make live pattern.

### Builder notes

- `/api/*` must be exempt from the old `chrissiena.com/bugs` redirect, as `/mcp` is, so a POST is
  never turned into the HTML front page.

## Part 3: The app

### Shape

- Tauri 2, Windows x64, per-user install (no admin prompt, so self-updates are silent).
- Lives in the tray. Clicking the tray icon opens the window; closing the window hides it. The tray
  menu has Open, Send now, and Quit.
- Starts with Windows (on by default, a setting turns it off), hidden in the tray.

### First run

One screen:
- **WoW folder:** found from Battle.net's install record in the registry, else the usual places,
  with Change. Under it, the clients found: every subfolder like `_retail_` or `_forever_` that has a
  `WTF` folder. Chris's are `_retail_`, `_classic_`, `_classic_era_`, `_anniversary_` and
  `_forever_`.
- **Send Snag reports automatically** (on), with one line saying what is sent: the reports Snag
  saves, with character and realm names already removed.
- **Nickname** (optional), sent with each report like on the paste page.
- **Sign in** (optional), with a line on why: your own addons' reports are never held back by the
  rate limit, and later you can install addons shared with you.
- Continue.

### Finding reports

- For every client and every account folder, the app watches
  `WTF/Account/<account>/SavedVariables/Snag.lua` (not the `.bak`). A file-change watch, with a
  check every 5 minutes as a backup.
- When it changes, the app reads the report strings out of `SnagDB.recent`: the quoted strings that
  start with `!Snag:1:`, with Lua's string escapes undone. It does not run or fully parse the Lua.
- A report the app has not seen before is **Waiting**.
- The app never writes to `Snag.lua` (WoW overwrites it at logout anyway).

### Sending

- Waiting reports go to `POST /api/reports` a few seconds after the file changes, up to 5 a call.
- The app keeps its own record, by the SHA-256 of each report string, in its app-data folder:
  **Sent** (with the receipt link), **Already sent** (duplicate), **Skipped** (rejected, with the
  reason), **Waiting** (including rate-limited ones, retried after `retry_after`), and when each
  status was set.
- When the switch is off, reports collect as Waiting and go out when it is turned on.
- No network: retry with backoff, quietly.
- The app sends only what Snag saved. It never adds the account folder name, the client folder name,
  the PC name or anything else.

### The window

- **Reports** tab: one row per report, newest first: the addon, the first line of the message, the
  client, when it happened, and its status. Clicking a row shows the same readable view as Snag's
  Details (addon and version, count and time, message, first lines of the stack) and, if sent, a
  link to its receipt on the site.
- **Settings** tab: the WoW folder and clients, the send switch, nickname, start with Windows, signed
  in as / Sign in / Sign out, and the app's version with Check for updates.
- A Tauri-and-HTML window; plain HTML, CSS and JS are enough (builder's call).

### The helper addon

- For each client with Snag installed (`Interface/AddOns/Snag`), the app writes
  `Interface/AddOns/SnagCompanion`:
  - TOC files that mirror Snag's own set (`SnagCompanion.toc`, `SnagCompanion_Mainline.toc` and so
    on), each copying the `## Interface:` line of Snag's matching TOC, so the helper is never out of
    date where Snag isn't. Rewritten whenever Snag's TOCs change.
  - `Seen.lua`, which sets the `SnagCompanion` global. Rewritten when the app starts and every hour
    while it runs. Writing an addon file while the game runs is safe: it is read at the next login or
    /reload.
- A client without Snag gets no helper. Uninstalling the app removes the helper folders.

### Self-update

- Tauri's updater plugin, signed with the app's own update key, manifest at
  `https://bugs.chrissiena.com/app/latest.json`.
- Settings has **Get test versions** (shown only when signed in as an admin), which reads the test
  channel. It is how Chris tries a draft before making it live.
- Checks at start, on waking from sleep, and every hour (Check for updates and the tray's Send now also check). A new version downloads and installs quietly, then the app
  restarts hidden in the tray. The Reports tab shows "Updated to x.y.z" once.

### Releases

- Repo `Chris221/SnagCompanion` (private), same standard as the addon repos where it applies:
  Dependabot, CI on pull requests (Rust build, clippy and tests), LF line endings.
- Build jobs run on Chris's own runner: `runs-on: [self-hosted, Windows, X64, tauri]`.
- A `vX.Y.Z` tag builds the installer in GitHub Actions, signs the update, and uploads both to the
  site with the upload token as a draft. Chris tries it and clicks Make live.

## Part 4: the addon manager (decided so far, designed later)

- Each addon's release workflow gets one more step after the packager: it uploads the zip to the
  site with an `upload` token, the same way it already sends to CurseForge, Wago and WoWInterface.
- Coach and ScanShare get release workflows (tags) for the first time, uploading to the site only.
  Only released versions reach the app, never main.
- On the site each addon is either open to anyone with the app or shared with accounts Chris names.
  Friends sign in with their own bugs.chrissiena.com account: the same accounts addon authors have
  today, not a second set. Chris invites a friend from the People page; a friend's account has no
  addons of its own, only the ones shared with it.
- When Chris makes an addon version live, every app it's shared with installs it at its next check,
  with no action from the friend. It takes effect at their next login or /reload.
- The app installs and updates the newest release into every client whose game version the addon
  supports.
- The site will then host addons as well as bugs; the bugs.chrissiena.com name may change later.

### Telling players about the app (with the public release)

Built in Snag 1.3.0 (2026-12-23), with `bugs.chrissiena.com/app` leading to the download page. Never on a Mac, which can't run
the app, nor for a player who has it. Snag only mentions the app once it can be downloaded, and only where a player is already
looking:

- The copy box (`/snag`) shows one quiet tip while it has reports to paste, for example
  "Tip: Snag Companion can send these for you. bugs.chrissiena.com/app". That is the moment a
  player is pasting by hand. The tip is not shown in companion mode.
- `/snag help` gets one line saying the app exists, when the app isn't running.
- The README and the addon-site pages get a short paragraph. Snag 1.2.0 shipped the app support without it; the
  paragraph to put back, with the download link added: "With the Snag Companion app installed and running, the chat line tells you the report is sent after you log out or /reload, so there is nothing to copy and paste. `/snag addons` and `/snag help` show whether the app is on, sending is off, or it hasn't run lately. Without the app, everything works as above." The
  changelog line for that release: "Works with the Snag Companion app: no copy and paste when it's running.
  `/snag addons` and `/snag help` show whether it is on."
- Never in the first-error chat line, never a popup, and never more than once a session. The chat
  line is the one thing every player sees; an addon that nags on errors gets uninstalled.
- Players who never open the copy box never see the tip.

## Left to the builder

- Rust crates for file watching, HTTP and JSON; the exact local record format.
- The HTML/CSS of the window, within the content above.
- The database migration for token kinds, login codes and app versions.
- Exact wording of the site's sign-in page and the app's statuses.
- The order to build parts 1 to 3 in (each works without the next).

## Interfaces between the parts (fixed before planning)

The three plans build against exactly these. A change here changes all three.

### Snag report strings (unchanged)

`!Snag:1:<base64 payload>:<crc32 hex>`, one line, no characters a Lua string would escape. The
payload is the header lines `addon=`, `version=`, `interface=`, `build=`, `flavor=`, `locale=`,
`count=`, `time=` (unix seconds), `dev=` (0 or 1), `message=`, then a blank line, then the stack
(`Core.encode` in Snag's `Core.lua`). The app finds them in `Snag.lua` with the pattern
`"(!Snag:1:[A-Za-z0-9+/]+=*:[0-9a-fA-F]+)"` and decodes the payload only for display.

### The helper addon (app writes, Snag reads)

Folder `Interface/AddOns/SnagCompanion/`:
- For every `Snag<suffix>.toc` in `Interface/AddOns/Snag/` (suffix may be empty, `_Mainline`,
  `_Vanilla`, ...), a `SnagCompanion<suffix>.toc`:
  ```
  ## Interface: <copied from Snag<suffix>.toc>
  ## Title: Snag Companion
  ## Notes: Tells Snag that Snag Companion sends its reports. Written by the Snag Companion app.
  ## Version: <app version>
  ## Dependencies: Snag
  Seen.lua
  ```
- `Seen.lua`, exactly one statement:
  `SnagCompanion = { app = "<app version>", seen = <unix seconds>, sending = <true|false> }`

### Site API (JSON, UTF-8, under `https://bugs.chrissiena.com`)

Auth, where noted: `Authorization: Bearer abg_...`. A token that is unknown, revoked or of the
wrong kind gets `401 {"error":"bad_token"}`; the app then forgets it (signed out) and, for
reports, retries without it. Other errors: `400 {"error":"bad_request"}` (bad JSON or shape),
`413 {"error":"too_large"}`, `429` with `Retry-After` only on the login endpoints.

- `POST /api/reports`, token optional (kind `app`).
  Body `{"reports": ["!Snag:1:..."], "nickname": "..."}`: 1 to 5 reports; `nickname` optional,
  same rule as the paste page, else `400 {"error":"bad_nickname"}`.
  `200 {"results": [...]}`, one per report, in order, each one of:
  `{"status":"stored","receipt":"<id>"}`, `{"status":"duplicate","receipt":"<id>"}`,
  `{"status":"rejected","reason":"unknown_addon"|"not_a_report"}`,
  `{"status":"rate_limited","retry_after":<seconds>}`.
  A receipt's page is `/r/<id>`.
- `POST /api/app/login`, no body. `200 {"code":"K7Q-4XM","device":"<secret, 43 chars>",
  "url":"https://bugs.chrissiena.com/app/connect?code=K7Q-4XM","expires_in":600,"interval":3}`.
- `POST /api/app/login/poll`, body `{"device":"..."}`. `200` with one of
  `{"status":"pending"}`, `{"status":"denied"}`, `{"status":"expired"}`,
  `{"status":"allowed","token":"abg_...","user":"<display name>","admin":true|false}`
  (`allowed` is answered once; a later poll gets `expired`).
- `GET /api/app/me`, token required. `200 {"user":"<display name>","admin":true|false}`.
- `POST /api/app/logout`, token required. `204`; the token is revoked.
- `GET /app/latest.json`, Tauri's static update manifest for the live version:
  `{"version":"0.1.0","notes":"...","pub_date":"<RFC 3339>","platforms":{"windows-x86_64":
  {"signature":"<.sig contents>","url":"https://bugs.chrissiena.com/app/files/0.1.0/<file>"}}}`.
  With `?channel=test` and an admin's `app` token: the newest draft if newer than live (or if nothing is live), else live.
  With no live version (and no test channel): `204`. All JSON POSTs carry `Content-Type: application/json`, else `400 bad_request`.
- `GET /app/files/<version>/<file>`: the installer. Drafts only with an admin's `app` token.
- `POST /api/app/versions`, token required (kind `upload`), `multipart/form-data`: `version`
  (semver), `notes`, `signature` (the `.sig` contents), `file` (the NSIS setup `.exe`).
  `201 {"version":"0.1.0","status":"draft"}`; `409 {"error":"exists"}` if that version exists.
- Browser pages (HTML): `/app/connect?code=` (signed in: shows the code, a token-name field
  prefilled "Snag Companion", Allow and Deny), `/app/download` (live version, unlinked until part
  4), `/admin/app` (versions list, Make live / roll back, and a Download link for any version, admin session only, for the first install of a draft).
