# Player reports: design

Date: 2026-12-18. Status: approved in conversation, written up for the builder.
Spans three repos: the site (Chris221/addon-bugs), Snag (Chris221/Snag) and Coffer (Chris221/Coffer).

## Why

Snag tells Chris about Lua errors in his addons. Coffer's real bugs are mostly not errors. They are
wrong numbers: herbs filed under Container, a deposit that lost its origin, a sale under the wrong
activity. Chris no longer wants to run in-game test rounds on every client. Players who use Coffer
on Retail, Mists, Classic Era and TBC Anniversary are now the testers. They need a way to say "this
looks wrong" in game and hand Chris something he can act on without asking them follow-up
questions.

## What the player sees

- `/coffer bug`, or a "Report a problem" link in the Coffer window, opens Snag's report box with
  Coffer chosen. `/snag report` opens the same box for any addon that uses Snag, with a choice of
  addon.
- The box asks "What went wrong?" in one line (up to 300 characters) and has a Make report button.
- Make report puts the report in Snag's existing copy box, selected, with the usual line: paste it
  at bugs.chrissiena.com. The report also joins Snag's saved reports, so `/snag` shows it later,
  and Clear empties it as it does for errors.
- Without Snag installed, `/coffer bug` prints one line: install Snag to report problems. There is
  no second report format.

## What a report carries

- Snag's existing `!Snag:1:` format, unchanged, so the site's parser and the copy box stay as they
  are.
- **message:** `[PLAYER_REPORT] AddOn '<folder>': <the player's note>`. The marker mirrors
  `[ADDON_ACTION_BLOCKED]`. Old sites would take it as an ordinary bug because the message names
  `AddOn '<folder>'`, which they already accept.
- **stack:** the addon's context block, up to Snag's 4000-character limit. Plain lines, newest last.
- **The header** as for errors: addon, version, interface, build, flavor, locale, count (1), time,
  dev.
- **Scrubbing:** Snag runs its existing scrub (the player's character and realm names) over the
  note and the context.

### Coffer's context block

- The last 30 things Coffer decided, newest last. Each line is the time (HH:MM:SS), the amount in
  copper (gold changes) or the count (item pickups), the category or origin Coffer gave it, and the
  item ID. Example lines: `14:46:20 -24 merchant spent`, `14:34:23 +1 item 2450 herbing`.
- The summary line comes first (the client, Coffer's version and whether the probe is on), then the lines above. The exact line formats are in Coffer's plan.
- **No player names**, neither other players' (mail senders, trade partners) nor alts'. Items appear
  as IDs.
- To have pickups in it, Coffer keeps a small always-on ring buffer of its recent decisions (money
  records and pickups with their origin), 30 entries, in its saved data so a report made after a
  /reload still has them.

## The site

- **Recognition:** a report whose message starts with `[PLAYER_REPORT]` is a player report.
- **Storage:** player reports are stored as bugs of a new kind, `player`. Every player report is
  its own bug: its fingerprint is the report itself, so player reports are never grouped with each
  other or with error bugs.
  - The bug's title is the note (the first 80 characters).
  - The context block is shown where a stack is shown.
- **Alerts:** a player report alerts Chris like a new error bug, labelled "Player report".
- **Admin list:** player reports carry a "Player report" tag. There is a filter for them, and the
  existing status flow applies (open, fixed in version, ignored).
- **Public lists and badges** never include player reports.
- **Unchanged:** the paste page, rate limits, receipts and dev mode. Dev reports are marked as
  tests and don't alert.

## Snag

- **A public hook for addons:** a global table with `API = 1` and two functions (named `SnagAPI`; see the calls below).
  - `SnagAPI.ReportProblem(folder)` opens the report box for that addon. It must be a Snag addon
    (`## X-Snag: 1`).
  - `SnagAPI.SetContext(folder, fn)` registers a function that returns the addon's context lines as one
    string. Snag calls it inside a pcall when the player clicks Make report. An error or a non-string
    result means no context, and the report is still made.
- **`/snag report [addon]`** opens the box. Without an addon, the box shows a choice of Snag addons.
- **Limits:** player reports count toward the 5 saved reports like errors do. They don't print the
  error chat line, and they don't count toward the three-lines-a-session cap.
- **README:** a "Report a problem" section for players, and the two functions for authors.

## Coffer

- `/coffer bug` and the "Report a problem" link (in the window's footer) call
  `SnagAPI.ReportProblem("Coffer")` when `SnagAPI` and `SnagAPI.API` exist. Otherwise they print the
  install line.
- At load, when Snag is there, Coffer registers its context function with `SnagAPI.SetContext`.
- **The ring buffer:** `CofferDB.recent`, 30 entries, written where Coffer records money
  (`Sessions.Record` callers) and where it files a pickup (`Bags.Pickup`). Each entry is
  `{ t, kind, amount, cat or origin, itemID }`.
- **README:** a line under "Reporting problems". **CHANGELOG:** a line that Retail and the Classic
  versions are new and to report anything odd with `/coffer bug`.

## Order

1. **The site**, so a player report is never rejected or mistaken for an error. Deploy it.
2. **Snag**: the hook, the box and `/snag report`. Release it, after Chris says so.
3. **Coffer**: the command, the link, the ring buffer and the context. It ships in Coffer's next
   release, which Chris times.

## Approaches considered

- **Chosen: Snag owns player reports, and each addon supplies its own context.** One format and one
  paste page, and Drink and ZeldaLoot get "report a problem" for free. The cost: a public hook in
  Snag, and Coffer's feature depends on a Snag release.
- **Coffer builds its own copy box and string.** Rejected: a second report format and parser for
  the site, and Snag's addons gain nothing.
- **Send reports in game, with addon messages to Chris's character.** Rejected:
  - addons can't reach the internet;
  - addon messages only reach players who are online on the same realm, or Battle.net friends;
  - it would send player data without asking;
  - messages to someone offline produce "No player named X is currently playing" spam.

## Goals, non-goals, anti-goals

- **Goals:**
  - a player can report a wrong number in under a minute;
  - the report alone is enough for Chris to start;
  - it works on all five clients.
- **Non-goals:**
  - automatic sending;
  - screenshots;
  - CSV;
  - reports for addons that don't use Snag.
- **Anti-goals:**
  - nagging players;
  - player or alt names in reports;
  - player reports on public bug lists;
  - player reports mixed into error bugs.

## Calls made after the builder check (Claude's calls; Chris may overrule)

1. **Snag's saved reports.**
   - Each player report takes its own slot. It skips the group dedupe in `Reporter:promote`, which would merge notes that differ only in numbers.
   - It doesn't use the count/dirty/re-encode path: it is encoded once, when made.
   - Make report shows only the new report in the copy box. `/snag` still shows every saved report.
2. **Site fingerprint:** a player report's fingerprint is its paste's SHA-256. Re-pasting the same report is caught as now, and two separate reports never merge.
3. **Where player reports show on the site.**
   - They are excluded on purpose (a `kind` check) from public lists and badges, not just by the two-network rule.
   - They do show in the admin list and in the MCP tools (`list_bugs`, `get_bug`, `get_report`).
   - `bug_summary` gives them their own counts ("player reports open").
4. **Alert and title.**
   - The title is the raw note with the `[PLAYER_REPORT] AddOn 'X': ` prefix removed: the first 80 characters, not normalized.
   - The alert reads "Player report: <addon> <version>" instead of "New bug: ...".
   - Its body is the note, the context's last 5 lines (the newest) and the summary line.
   - The same alert settings apply as for errors.
5. **Migration:** `kind` goes on `bugs` only, `error` or `player`, and existing rows get `error`.
6. **Coffer's context.**
   - Gold changes come from the existing `CofferDB.events`: its last 20 records, one line per record, labelled with `cat`.
   - Pickups get their own buffer, `CofferDB.recentPickups`, 20 entries, written inside `Bags.Pickup`'s `add()`. That way an auto-loot flood can't push the gold changes out.
   - The report merges both by time, newest last. A gold line has no item field.
   - So "the last 30 things" in the context-block section above reads as up to 20 gold changes plus up to 20 pickups.
7. **The summary line's probe flag** is whether the probe is on right now (`state.probe`).
8. **Snag's public hook.**
   - It is a new global `SnagAPI` table, separate from the addon's internal `Snag`, so `Start` never leaks and the name doesn't collide with others.
   - `SnagAPI.ReportProblem("Snag")` works for Snag itself.
   - Called with a folder that isn't a Snag addon, it prints one chat line and does nothing else.
   - Coffer checks for `SnagAPI` and `SnagAPI.API`.

## Left to the builder

- The look of the report box (Snag's existing frame style), and where exactly the link sits in
  Coffer's footer.
- The migration's shape for the `kind` column. Existing bugs get `error`.
- How the admin list shows the tag and the filter, following its current markup.
- The exact text of Coffer's context lines, within the rules above.
