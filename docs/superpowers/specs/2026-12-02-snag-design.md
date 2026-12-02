# Snag: design

Date: 2026-12-02. Status: draft for approval.

## Why

Drink and ZeldaLoot Classic each carry their own copy of a bug reporter (`BugReport.lua` and
`BugReportCore.lua`, kept byte-identical by hand). It catches the addon's own Lua errors and gives the
player a copyable report string to paste at chrissiena.com/bugs, where the addon-bugs site stores it,
groups it with others of the same bug, and alerts Chris.

Pulling that reporter out into its own addon, **Snag**, so that:

- it updates on its own schedule, without re-releasing every addon that uses it;
- addon managers (CurseForge app, WowUp) install and update it automatically as a dependency;
- errors from every participating addon land in one list, one copy box and one paste;
- future addons get reporting by adding two TOC lines, with no code copied in.

Neither addon has released the reporter yet, so nothing has to be migrated for players.

## Goals

- A standalone addon, folder `Snag`, that catches Lua errors and blocked-action events for every
  installed addon that opts in, and keeps one account-wide list of reports.
- Opt-in by TOC metadata only. A participating addon ships no reporter code.
- One chat line when there is something to report; one slash command, `/snag`, to copy every saved
  report at once.
- Report strings start `!Snag:1:`; the site accepts them.
- Runs on every client ZeldaLoot supports: Retail (Mainline), WoW Forever, Mists, Cata, Wrath, TBC,
  Vanilla.
- Same release pipeline as Drink, plus ZeldaLoot-style per-game TOCs kept current by the daily updater.

## Non-goals

- An error browser. Snag does not show errors to read; BugSack and others do that. Snag's only UI is
  the chat line and the copy box.
- Sending anything over the network. The addon can't; the player pastes.
- Reporting errors for addons that haven't opted in.
- Keeping `!CSBug:` working. Only test pastes ever used it.

## Anti-goals (would make this a failure even if it works)

- **A missing or broken Snag stops an addon from working.** Participating addons list Snag as an
  optional dependency, never a required one, and Snag's own failures are caught and silenced after one
  chat line (as the reporter does today).
- **Snag nags.** Chat lines are rate-limited; a player can turn them off.
- **Snag fights other error addons.** With BugGrabber present Snag listens to it rather than taking
  the error handler; without it, Snag chains the existing handler and never swallows errors.
- **Personal data in reports.** The current scrub (character and realm names out, addon paths kept)
  stays.

## Constraints

- WoW Lua 5.1 in game; tests run under plain Lua 5.4 through an `env` shim (as today).
- The report wire format stays `<prefix>1:<base64 payload>:<crc32 hex>` with the same payload fields
  (`addon`, `version`, `interface`, `build`, `flavor`, `locale`, `count`, `time`, `dev`, `message`,
  blank line, stack). Only the prefix changes: `!CSBug:` → `!Snag:`.
- The site's paste limit is 5 reports; the saved list is capped at 5 to match.
- The site only accepts addon names on its allowed list (`config.php`); each new participating addon
  needs adding there.
- A newly installed addon is only loaded after a client restart, not a `/reload`.

## Approaches considered

1. **Standalone addon, BugGrabber-style (chosen).** Own folder, own SavedVariables, own release. Addon
   managers install it via the CurseForge "Required Dependency" relation; the TOCs say `OptionalDeps`
   so a hand install without it still works. Centralizes naturally: one saved list, one command, one
   chat voice. Cost: a third project to release.
2. **Embedded LibStub library** in each addon's `Libs/`. Nothing extra to install, but it only updates
   when a host addon re-releases, and an embedded library can't own SavedVariables, which makes a
   shared cross-addon list awkward. Rejected: works against the reasons for doing this.
3. **Keep copying the files into each addon (today).** No new project, but every fix means re-releasing
   every addon, and reports stay split per addon. Rejected.

## Design

### Opting in

A participating addon adds to every one of its TOC files:

```
## OptionalDeps: Snag
## X-Snag: 1
```

`OptionalDeps` makes Snag load first when present. At `ADDON_LOADED` for Snag itself and again at
`PLAYER_LOGIN`, Snag walks the addon list (`C_AddOns.GetNumAddOns` / `GetAddOnInfo`, with the old
global functions as fallback) and records every addon whose `X-Snag` metadata is `1`: its folder name
and `## Version`. `## Title` is not used for display (it often holds colour codes); the folder name
is what chat shows and what the site's allowed list matches.

Snag opts itself in (`## X-Snag: 1` in its own TOC), so bugs in Snag are reported like any other.

### Catching errors (moved from BugReport.lua, logic unchanged unless stated)

- **BugGrabber present:** listen on its callbacks and poll as today; scan what it already holds at
  startup. One hook serves every participating addon.
- **No BugGrabber:** chain `seterrorhandler` once, take the exact error stack via
  `GetCallstackHeight`/`GetErrorCallstackHeight` (fallback `debugstack` with reporter frames dropped).
- **Blocked actions:** `ADDON_ACTION_BLOCKED` / `ADDON_ACTION_FORBIDDEN`, matched against the
  participating set by the event's addon name, formatted as the canonical English message.
- **Ownership (new):** today the reporter asks "is this mine?". Snag asks "whose is this?": the
  participating addon whose path appears first in the message; failing that, the first stack frame
  from a participating addon's own files (frames under its `Libs/` don't count, as today); failing
  both, the error is dropped. Blocked actions use the event's addon name.
- Secret values (`issecretvalue`) are skipped, as today.

### Reports and grouping

- Encoding, scrubbing, truncation limits and CRC are unchanged; prefix `!Snag:1:`.
- `addon=` is the owning addon's folder name; `version=` its `## Version`.
- Session dedupe (repeats bump the count, re-encode at most once a second) is per owning addon plus
  the existing dedupe key.
- The saved list keeps up to 5 report strings across all addons, newest first. A new report replaces
  saved ones of the same site bug, using the copy of the site's grouping rule (`reportGroup`) and the
  shared fixture `tests/fixtures/bug-groups.txt`. The fixture stays byte-identical with the site's
  copy in addon-bugs.
- `dev=1` when dev mode is on; the site stores those but never alerts or counts them.

### What the player sees

- **Chat line instead of the popup.** The first time a bug is caught in a session:
  `[Snag] Drink hit an error. Type /snag to copy the report.` "One bug" means one site bug (same
  `reportGroup` key). At most one line per bug per session and
  at most 3 lines per session in total (today's prompt cap). Nothing is printed in combat; a line that
  comes due in combat prints when combat ends.
- **`/snag`** (or `/snag show`): the copy box with every saved report, one per line, and the hint
  "Press Ctrl+C, then paste them all at chrissiena.com/bugs" (singular wording for one report).
  "No errors captured." when empty. The copy box hides on entering combat, as today.
- **`/snag quiet`**: toggles the chat line off/on (replaces the popup's "Don't ask again" and `reset`).
- **`/snag dev`**: toggles dev mode. **`/snag crash`**: raises a test error owned by Snag, only in dev
  mode.
- **`/snag clear`**: empties the saved list.
- The popup, its "Not now"/"Don't ask again" buttons and the `/drink bug` and ZeldaLoot bug
  subcommands are removed. Each addon's own help may point to `/snag` when Snag is loaded; that's the
  only Snag-aware code an addon may carry, and it must work when Snag is missing.

### Saved data

`## SavedVariables: SnagDB`, account-wide: `{ dev = false, quiet = false, recent = {} }`. Drink's old
`global.bugReport` default and ZeldaLoot's equivalent are removed; stale saved keys are harmless.

### Repository layout (`Chris221/Snag`)

```
Snag/                 the addon folder (what ships)
  Snag_Mainline.toc  Snag_Mists.toc  Snag_Cata.toc  Snag_Wrath.toc  Snag_TBC.toc  Snag_Vanilla.toc
  Snag_Camelot.toc     (WoW Forever: the client loads _Camelot, as GTFO shows, and it is the only Forever suffix the BigWigs packager reads)
  Snag.toc             (fallback for a client no suffix matches; mirrors Mainline)
  Core.lua             (today's BugReportCore.lua, renamed)
  Snag.lua             (today's BugReport.lua, reworked for many addons)
tests/                 run.lua, fake_env.lua, bit_shim.lua, the moved tests, fixtures/bug-groups.txt
tools/release-notes.sh
.github/workflows/     tests.yml, release.yml, update-interface.yml
.pkgmeta  build.js  package.json  CHANGELOG.md  README.md  LICENSE (GPL-3.0, as Drink)
```

Interface numbers start from ZeldaLoot's current TOCs (120105, 120107 / 16001 / 50504 / 40402 / 38002
/ 20506 / 11509). Every TOC carries `## X-Snag: 1`, `## SavedVariables: SnagDB`, `## Version`, and
the CurseForge/Wago/WoWI project IDs once Chris creates the projects.

### Release pipeline (copied from Drink, adapted)

- **tests.yml:** Lua tests, `npm run build`, and a BigWigs packager dry run on every push to main and
  every PR.
- **release.yml:** on a `v*` tag, run tests, write release notes from CHANGELOG (tag must match
  `## Version`), then BigWigs packager uploads to GitHub, CurseForge, Wago and WoWInterface. Secrets:
  `CF_API_TOKEN`, `WAGO_API_TOKEN`, `WOWI_API_TOKEN`.
- **update-interface.yml:** daily `p3lim/toc-interface-updater@v4` over the per-game TOCs, then
  `peter-evans/create-pull-request`. The updater's Forever rule matches no `.toc` filename, so keep
  ZeldaLoot's correction step for `Snag_Camelot.toc`: restore it, read WoW Forever's version from
  `us.patch.battle.net:1119/wowf/versions`, and leave the file unchanged if that fails. The fallback
  `Snag.toc` has no suffix and gets retail versions, which is what it mirrors.
- **build.js:** local zip of `Snag/` plus `release.json`, as Drink's.
- `release-notes.sh`, `build.js` and the packager read the version and project IDs from
  `Snag_Mainline.toc`; every TOC carries the same `## Version` and IDs. Confirm with the packager dry run.

### Changes elsewhere

- **Drink** (`feat/bug-reports`, unreleased): delete `BugReport.lua`, `BugReportCore.lua`, their TOC
  entries, the `BugReport.Start` call, the `bugReport` saved default, the `/drink bug` subcommand and
  its tests; add the two TOC lines. The Lua tests for the reporter move to Snag.
- **ZeldaLoot** (`feat/bug-reports`, unreleased): the same, across all 8 TOCs, plus its slash help
  line.
- **addon-bugs:** prefix `!CSBug:` → `!Snag:` in the parser, the bulk-paste splitter, the paste page
  text and the tests (including the shared fixture, regenerated with the new prefix); add `Snag` to the
  allowed addons. Deploy before the addons release.
- **CurseForge (Chris):** create the Snag project (slug `snag`). CurseForge keeps relations per
  uploaded file, so a relation set by hand can drop off at the next upload:
  - Drink releases through the packager: add `required-dependencies: [snag]` to Drink's `.pkgmeta`.
  - ZeldaLoot uploads by hand: tick Snag as a Required Dependency in the upload form each release.

### Release order

0. Merge addon-bugs `test/shared-bug-groups` (the shared fixture) before the prefix change.
1. Site accepts `!Snag:` (and `Snag` as an addon).
2. Snag 1.0.0 released on all four hosts.
3. Drink and ZeldaLoot released with the two TOC lines and the CurseForge relation set.

### Testing

- The existing reporter tests move to Snag and are reworked for many addons: ownership across two
  fake addons, one shared saved list, the chat-line caps, combat deferral, `quiet`/`dev`/`clear`.
- The shared grouping fixture runs in Snag's tests and the site's.
- In game, on each client Chris plays: install Snag via the game-folder junctions, force errors in
  Drink and ZeldaLoot, check one chat line each, one `/snag` box holding both, and one paste landing on
  the right bugs.

## Left to the builder

- Internal module structure of `Snag.lua`, names of local functions, the exact `env` surface.
- The exact chat colours and wording of secondary messages (usage, toggles).
- Whether discovery also re-runs on `ADDON_LOADED` for load-on-demand addons (nice to have).
- README and CHANGELOG wording.
