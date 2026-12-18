# Player reports: Snag implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A player can make a report by hand for any addon that uses Snag, either with `/snag report [addon]` or through the addon's own call to `SnagAPI.ReportProblem`. The report has a one-line note and the addon's own context, and it is pasted at the site like an error report.

**Architecture:**
- The Reporter gains `report(folder, note)` (encode once, own saved slot, show alone), a context registry, and `openReport(folder)`, which asks for the note through a new `env.askNote`.
- `Init.lua`, the only file that touches WoW globals, defines the `SnagAPI` global, which delegates to `ns.reporter`.

**Tech Stack:** Lua 5.1 (the game) and 5.4 (tests), WoW UI frames in `buildRealEnv`.

**Spec:** docs/superpowers/specs/2026-12-18-player-reports-design.md in this worktree. Read "What the player sees", "What a report carries", "Snag", and calls 1 and 8.

**Worktree:** C:\Users\Chris\Documents\GitHub\Snag-player-reports (branch `feat/player-reports`). Don't release. Releases are a `release/<version>` PR plus a tag, and only when Chris says so.

## Global Constraints

- **The message** is exactly `[PLAYER_REPORT] AddOn '<folder>': <note>`.
- **The note:**
  - Trim it.
  - Flatten its newlines to spaces.
  - Cap it at 300 characters with `Core.truncateUtf8`.
  - An empty note makes no report.
- **The stack** is the addon's context string, scrubbed with `self:scrub`. `Core.encode` caps it at 4000.
- **Encoding:**
  - The header is unchanged (`Core.encode`), with `count = 1`.
  - `dev` follows `/snag dev`, as for errors.
- **Saved reports:**
  - A player report goes in at `recent[1]` and the list is trimmed to `MAX_RECENT`, with no `promote` and no group dedupe.
  - It never prints the error chat line and never counts toward `MAX_LINES`.
- **Make report** shows only that report in the copy box (`HINT`). The box's Clear works as it does now.
- **The global:**
  - `SnagAPI = { API = 1, ReportProblem = function(folder), SetContext = function(folder, fn) }`.
  - Both functions do nothing, with no error, when `ns.reporter` is nil.
- **Not a Snag addon:** `ReportProblem` with a folder that has no `## X-Snag: 1` (`versions[folder] == nil`) prints `<folder> doesn't use Snag.` through `env.print` with `TAG`. `"Snag"` itself is allowed.
- **Lua 5.1 only:** no `//`, `goto` or `table.unpack`.

## Review Focus

1. **A context function that errors, returns a non-string, or returns more than 4000 bytes.** The report is still made (no context, or the context capped), and there is no Lua error. Task 1.
2. **A note with newlines, more than 300 characters, or only spaces.** It is flattened, capped, or produces no report. Task 1.
3. **Snag failed to start** (`ns.reporter` nil). `SnagAPI.ReportProblem` and `SnagAPI.SetContext` do nothing and raise nothing. Task 3.
4. **`/snag report coffer` in the wrong case** still finds `Coffer`. An unknown name prints one line. Task 2.
5. **Six player reports in a row** leave five saved, newest first, and error reports are not merged with them. Task 1.

---

### Task 1: Reporter player reports and context registry

**Files:**
- Modify: `Snag/Snag.lua`: `Snag.Start` gets the field `contexts = {}`, plus the new methods.
- Test: `tests/test_snag.lua`

**Interfaces:**
- Produces:
  - `Reporter:SetContext(folder, fn)`: stores `fn` when it is a function, and clears it when `fn` is nil.
  - `Reporter:report(folder, note) -> string|nil`:
    - builds, encodes and saves the report, shows it with `showCopy(report, nil, details)`, and returns the report string;
    - returns nil for an empty note or an unknown folder, and prints the line for an unknown folder.
  - `Reporter:Report(folder, note)`: the guarded public wrapper, like `Capture`.

- [ ] **Step 1: Write the failing tests** in `tests/test_snag.lua`, using `start()`, `fakeEnv`, `field()`, `stackOf()` and `acceptedOK()`:
  - `snag: a player report carries the note and the context`. After `SetContext("Drink", function() return "summary\nline" end)` and `Report("Drink", "herbs under Container")`:
    - `field(r,"message")` is `[PLAYER_REPORT] AddOn 'Drink': herbs under Container`;
    - `stackOf` is `summary\nline`;
    - `count` is `1`;
    - `acceptedOK(report, "Drink")` passes;
    - `env.copies` has exactly one entry, whose text is that report.
  - `snag: a player report's note is trimmed, flattened and capped`:
    - newlines become spaces;
    - 400 characters become 300;
    - `"   "` makes no report (`env.copies` is empty and `st.recent` is empty).
  - `snag: a broken context still makes the report`: a context that errors, one that returns `42`, and one that returns 5000 characters each give a report, with stack `""`, `""` and 4000 bytes respectively.
  - `snag: player reports take their own slots`. Two `Report` calls with notes `herbs 1234 wrong` and `herbs 5678 wrong` leave 2 entries in `st.recent`. Six calls leave 5, newest first. An error captured with `Capture` afterwards does not remove them.
  - `snag: a player report prints no chat line`: `announced(env)` is empty.
  - `snag: reporting for an addon that doesn't use Snag`: `Report("Other", "x")` returns nil, and `env.printed` has `TAG .. " Other doesn't use Snag."`.
  - `snag: player reports are scrubbed`: the player's name in the note or the context becomes `<player>`.
  - `snag: dev player reports are marked`: with `st.dev`, the field `dev` is `1`.
- [ ] **Step 2: Run them and expect failures.** `lua tests/run.lua test_snag`.
- [ ] **Step 3: Implement** the three methods. `report` calls the context inside `pcall` and keeps the result only when it is a string. The message is built after the note is cleaned. `Core.encode` gets the same fields as `Reporter:encode`, with `count = 1`, then the report is inserted and trimmed as in the Global Constraints. It uses `Core.details({report}, self.env.date)` for the Details view.
- [ ] **Step 4: Run both Lua versions and expect a pass.** `lua tests/run.lua`, then `MSYS_NO_PATHCONV=1 wsl -d Ubuntu -- bash -c "cd /mnt/c/Users/Chris/Documents/GitHub/Snag-player-reports && lua5.1 tests/run.lua"`.
- [ ] **Step 5: Commit.** `git commit -m "Reporter: player reports with a note and the addon's context, each in its own saved slot"`

### Task 2: The note box and `/snag report`

**Files:**
- Modify:
  - `Snag/Snag.lua`:
    - `Reporter:openReport(folder)`;
    - `runSlash`: `report [addon]`, and the usage string becomes `Usage: /snag [show | report [addon] | addons | quiet | dev | clear | crash | help]`;
    - `buildRealEnv`: `env.askNote(folders, chosen, onSubmit)`, a second small DIALOG frame.
  - `README.md`:
    - a `/snag report [addon]` row in the players' table;
    - a short "Report a problem" paragraph: what it's for, that it includes the addon's recent activity, and that you paste it like an error report.
  - `CHANGELOG.md`: a new `### Unreleased` section above 1.0.4, with "Report a problem by hand: `/snag report`, or an addon's own report button".
- Test: `tests/test_snag.lua` (`fakeEnv` gets `askNote`, which records its calls), `tests/test_init.lua`

**Interfaces:**
- `env.askNote(folders, chosen, onSubmit)`:
  - `folders` is the list of Snag folders;
  - `chosen` is the folder or nil;
  - `onSubmit(folder, note)` is called when the player clicks Make report with a note.
- `Reporter:openReport(folder)`:
  - With a folder, it resolves the folder case-insensitively against `self.folders` plus `"Snag"`, then calls `env.askNote(self.folders, resolved, function(f, n) self:Report(f, n) end)`.
  - An unknown name prints the line from Task 1 and asks nothing.
  - With no folder, it opens the box with a choice of addons.
- In-game box: one line asking "What went wrong?", a one-line EditBox (`SetMaxLetters(300)`), an addon chooser shown only when `chosen` is nil (cycle buttons or a dropdown; builder's choice), Make report and Cancel buttons, and Escape closes it.

- [ ] **Step 1: Write the failing tests.**
  - `snag: /snag report opens the note box for an addon`:
    - `HandleSlash("report drink", say)` makes one `askNote` call, with `chosen == "Drink"`;
    - calling its `onSubmit("Drink", "x")` makes a report;
    - `HandleSlash("report", say)` gives `chosen == nil`;
    - `HandleSlash("report nope", say)` prints the not-a-Snag-addon line.
  - Update the existing usage assertions (test_snag.lua near l.780 and l.815) to the new usage string.
  - `init: the note box makes a report`, using the `withGame` stubs:
    - `ns.reporter:openReport("Drink")` builds a frame with an editable box;
    - setting its text and firing the Make report button's `OnClick` shows the copy box with a `[PLAYER_REPORT]` report.
    - Add `GetText` support to the stub if needed.
- [ ] **Step 2: Run them and expect failures.**
- [ ] **Step 3: Implement.** Follow the copy box's construction (`panel`, `UIPanelButtonTemplate`, OnEscapePressed).
- [ ] **Step 4: Run both Lua versions and expect a pass.**
- [ ] **Step 5: Commit.** `git commit -m "/snag report opens a note box; Make report puts the player report in the copy box"`

### Task 3: The `SnagAPI` global for addons

**Files:**
- Modify:
  - `Snag/Init.lua`: define `SnagAPI` once Snag is set up. Each function is wrapped in `pcall`, and does nothing when `ns.reporter` is nil.
  - `README.md` ("For addon authors"):
    - `SnagAPI.ReportProblem(folder)` and `SnagAPI.SetContext(folder, fn)`;
    - check `SnagAPI and SnagAPI.API` first;
    - keep the context plain lines and free of player names.
- Test: `tests/test_init.lua`. Add `SnagAPI = false` to `withGame`'s `G` table so it resets between tests.

**Interfaces:**
- Produces the global contract that Coffer's plan consumes: `SnagAPI.API == 1`, `SnagAPI.ReportProblem(folder)`, `SnagAPI.SetContext(folder, fn)`.

- [ ] **Step 1: Write the failing tests.**
  - `init: SnagAPI reaches the reporter`:
    - after load, `SnagAPI.API == 1`;
    - `SnagAPI.SetContext("Drink", fn)` followed by `ns.reporter:Report("Drink","x")` puts `fn`'s text in the stack;
    - `SnagAPI.ReportProblem("Drink")` opens the note box.
  - `init: SnagAPI is harmless when Snag failed to start`: with `ns.reporter` forced nil, both calls return without error.
- [ ] **Step 2: Run them and expect failures.**
- [ ] **Step 3: Implement.** `ReportProblem` calls `ns.reporter:openReport(folder)`; `SetContext` calls `ns.reporter:SetContext(folder, fn)`.
- [ ] **Step 4: Run both Lua versions and expect a pass.**
- [ ] **Step 5: Commit.** `git commit -m "SnagAPI: addons can open the report box and give their context"`

### Finish

- [ ] Push `feat/player-reports` and open a PR to `main`, titled "Player reports". Release only when Chris says so.
