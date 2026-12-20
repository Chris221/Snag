# Snag Companion, part 1 (Snag) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Snag keeps 50 saved reports and, when the Snag Companion app is running and sending, tells players the app sends their reports after logout or /reload instead of asking them to `/snag` and paste.

**Architecture:** All logic stays in `Reporter` (Snag/Snag.lua), which reaches WoW only through `env`. One new env call, `env.companion()`, returns the `SnagCompanion` global the app's helper addon sets; one more, `env.isLoggedIn()`, lets chat lines wait for login so the helper (which loads after Snag) is visible when a line prints. Init.lua's existing PLAYER_LOGIN handler flushes waiting lines.

**Tech Stack:** Lua 5.1 (the game) and 5.4 (local), the repo's own test runner (`lua tests/run.lua`).

**Spec:** `docs/superpowers/specs/2026-12-20-snag-companion-design.md` ("Part 1: Snag" and "Interfaces between the parts").

## Global Constraints

- Runs on Lua 5.1: no `goto`, no integer division `//`, no `utf8` library.
- `MAX_RECENT = 50` saved reports; `MAX_PASTE = 5` shown in the copy box (the most the paste page takes).
- Companion mode: `SnagCompanion` is a table, `sending == true`, `seen` is a number, and `time() - seen <= 3 * 24 * 3600`.
- Exact copy (the `%s` is the addon folder):
  - chat line: `|cffff7a3c[Snag]|r %s hit an error. Snag Companion sends it after you log out or /reload.`
  - player-report copy box hint: `Saved. Snag Companion sends it after you log out or /reload.`
  - copy box hint with more than 5 saved: `Newest 5 of %d. Press Ctrl+C, then paste them all at bugs.chrissiena.com`
  - status line, on: `Snag Companion %s: on` (the app version)
  - status line, not sending: `Snag Companion %s: sending is off`
  - status line, stale: `Snag Companion: not running (last seen %s)` (`env.date(seen)`)
- Outside companion mode, behavior and copy are exactly today's.
- Never list a file in a TOC that may be missing (missing files become reported errors).
- Never name other addons or apps that ideas came from, in code, docs or commits.
- Tests: `lua tests/run.lua` must print no failures on Lua 5.4 (CI also runs 5.1).

## Review Focus

1. A malformed `SnagCompanion` global (a string; `seen` a string; `sending` missing or `"true"`) must count as absent and never raise. Test in Task 2.
2. An error raised during the loading screen, before the helper addon has loaded, must print the companion line once logged in, not the `/snag` line. Test in Task 3.
3. A `seen` time in the future (the PC clock moved back) still counts as on. Test in Task 2.
4. With 50 saved reports, `/snag` copies exactly the newest 5, one per line, and Details covers the same 5. Test in Task 1.
5. `/snag quiet` still silences the companion line, and the per-session limit of 3 lines still holds. Test in Task 3.

---

### Task 1: Keep 50 reports, copy the newest 5

**Files:**
- Modify: `Snag/Snag.lua` (constants near the top; `Reporter:promote`, `Reporter:report`, `Reporter:show`)
- Test: `tests/test_snag.lua`

**Interfaces:**
- Produces: `MAX_RECENT = 50`, `MAX_PASTE = 5` (file locals); `HINT_SOME` format string (exact copy above).

- [ ] **Step 1: Write the failing tests** (replace `"snag: recent capped at 5, newest first"`)

```lua
-- 52 distinct errors: letters only, since digits are stripped from the dedupe key.
local function letters(i) return string.rep("x", i) end

test("snag: recent capped at 50, newest first", function()
  local r, _, st = start()
  for i = 1, 52 do r:Capture("Interface/AddOns/Drink/X.lua:1: boom" .. letters(i), "") end
  eq(#st.recent, 50)
  eq(field(st.recent[1], "message"), "Interface/AddOns/Drink/X.lua:1: boom" .. letters(52))
  eq(field(st.recent[50], "message"), "Interface/AddOns/Drink/X.lua:1: boom" .. letters(3))
end)

test("snag: show copies the newest 5 of many and says so", function()
  local r, env, st = start()
  for i = 1, 7 do r:Capture("Interface/AddOns/Drink/X.lua:1: boom" .. letters(i), "") end
  r:HandleSlash("show", function() end)
  local copy = env.copies[#env.copies]
  eq(copy.text, table.concat({ st.recent[1], st.recent[2], st.recent[3], st.recent[4], st.recent[5] }, "\n"))
  eq(copy.hint, "Newest 5 of 7. Press Ctrl+C, then paste them all at bugs.chrissiena.com")
  local _, n = copy.details:gsub("boomx", "")
  eq(n, 5, "details cover the same 5")
end)

test("snag: player reports share the 50 cap", function()
  local r, _, st = start()
  for i = 1, 50 do r:Capture("Interface/AddOns/Drink/X.lua:1: boom" .. letters(i), "") end
  r:Report("Drink", "looks wrong")
  eq(#st.recent, 50)
  truthy(field(st.recent[1], "message"):find("[PLAYER_REPORT]", 1, true))
end)
```

Check `Core.details` output for how each report's message appears before relying on the `gsub` count; adjust the counted text to something that appears once per report if needed. Keep `"snag: show copies every saved report, one per line"` (3 reports, hint unchanged).

- [ ] **Step 2: Run to see them fail**

Run: `lua tests/run.lua`
Expected: the three new tests FAIL (`#st.recent` is 5; hint is the old one).

- [ ] **Step 3: Implement**

`MAX_RECENT = 50`; new `MAX_PASTE = 5 -- the most the site takes in one paste`; `local HINT_SOME = "Newest %d of %d. Press Ctrl+C, then paste them all at bugs.chrissiena.com"`. `promote` and `report` keep capping at `MAX_RECENT`. `show` takes the first `MAX_PASTE` strings, and uses `HINT_SOME:format(MAX_PASTE, saved)` when more than `MAX_PASTE` strings are saved, else today's hints. Update the comment on `show`.

- [ ] **Step 4: Run the tests**

Run: `lua tests/run.lua`
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add Snag/Snag.lua tests/test_snag.lua
git commit -m "Keep 50 saved reports; /snag copies the newest 5"
```

### Task 2: Know when Snag Companion is on

**Files:**
- Modify: `Snag/Snag.lua` (new `Reporter:companion()`, `buildRealEnv`)
- Test: `tests/test_snag.lua` (`fakeEnv` gains `companion` and `loggedIn`)

**Interfaces:**
- Consumes: the helper's global `SnagCompanion = { app = "<version>", seen = <unix seconds>, sending = <bool> }` (spec, "The helper addon").
- Produces: `env.companion() -> table|nil` (real env: `type(SnagCompanion) == "table" and SnagCompanion or nil`); `Reporter:companion() -> "on" | "off" | "stale" | nil, info` where `info` is the global (nil when absent or malformed). `"on"` is companion mode; `"off"` means fresh but `sending` false; `"stale"` means `seen` older than 3 days. `COMPANION_FRESH = 3 * 24 * 3600`.

- [ ] **Step 1: Write the failing tests**

In `fakeEnv`: `function env.companion() return env.helper end` and `function env.isLoggedIn() return env.loggedIn ~= false end`.

```lua
local DAY = 24 * 3600
local function helper(o) local h = { app = "0.1.0", seen = 1764650000, sending = true } for k, v in pairs(o or {}) do h[k] = v end return h end

test("snag: companion is on when fresh and sending", function()
  local r = start({ env = { helper = helper() } })
  eq(r:companion(), "on")
end)

test("snag: companion states", function()
  eq(start():companion(), nil)
  eq(start({ env = { helper = helper({ sending = false }) } }):companion(), "off")
  eq(start({ env = { helper = helper({ seen = 1764650000 - 3 * DAY }) } }):companion(), "on")
  eq(start({ env = { helper = helper({ seen = 1764650000 - 3 * DAY - 1 }) } }):companion(), "stale")
  eq(start({ env = { helper = helper({ seen = 1764650000 + 5 * DAY }) } }):companion(), "on", "clock moved back")
end)

test("snag: a malformed companion global counts as absent", function()
  for _, bad in ipairs({ "yes", helper({ seen = "1764650000" }), helper({ sending = "true" }), helper({ sending = nil }) }) do
    local r = start({ env = { helper = bad } })
    eq(r:companion(), nil)
  end
end)
```

`fakeEnv`'s `env.clock` is `1764650000`.

- [ ] **Step 2: Run to see them fail**

Run: `lua tests/run.lua`
Expected: FAIL, `companion` is nil (method missing).

- [ ] **Step 3: Implement `Reporter:companion()`**

Read `self.env.companion` defensively (`self.env.companion and self.env.companion()`), check the types listed above, then compare `self.env.time() - seen` with `COMPANION_FRESH`. Add `env.companion` and `function env.isLoggedIn() return IsLoggedIn() and true or false end` to `buildRealEnv`.

- [ ] **Step 4: Run the tests**

Run: `lua tests/run.lua`
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add Snag/Snag.lua tests/test_snag.lua
git commit -m "Snag knows when Snag Companion is running and sending"
```

### Task 3: Companion chat line, waiting for login, player-report hint

**Files:**
- Modify: `Snag/Snag.lua` (`LINE_COMPANION`, `COMPANION_SAVED`, `Reporter:flush`, `Reporter:report`, new `Reporter:OnLogin`)
- Modify: `Snag/Init.lua` (PLAYER_LOGIN branch)
- Test: `tests/test_snag.lua`, `tests/test_init.lua`

**Interfaces:**
- Consumes: `Reporter:companion()` (Task 2), `env.isLoggedIn()`.
- Produces: `Reporter:OnLogin()`: guarded; runs `discover()` then `flush()`. Init.lua's PLAYER_LOGIN branch calls `ns.reporter:OnLogin()` in place of `ns.reporter:discover()`.

- [ ] **Step 1: Write the failing tests**

```lua
local function COMPANION_LINE(folder) return TAG .. " " .. folder .. " hit an error. Snag Companion sends it after you log out or /reload." end

test("snag: companion mode changes the chat line", function()
  local _, env = start({ env = { helper = helper() } })
  env.handler(OWN)
  eq(env.printed, { COMPANION_LINE("Drink") })
end)

test("snag: a stale or non-sending companion keeps today's line", function()
  for _, h in ipairs({ helper({ sending = false }), helper({ seen = 1764650000 - 4 * DAY }) }) do
    local _, env = start({ env = { helper = h } })
    env.handler(OWN)
    eq(env.printed, { LINE("Drink") })
  end
end)

test("snag: lines wait for login and use the helper loaded by then", function()
  local r, env = start({ env = { loggedIn = false } })
  env.handler(OWN)
  eq(env.printed, {})
  env.loggedIn = true
  env.helper = helper()
  r:OnLogin()
  eq(env.printed, { COMPANION_LINE("Drink") })
end)

test("snag: quiet and the 3-line limit hold in companion mode", function()
  local r, env, st = start({ env = { helper = helper() } })
  for _, s in ipairs({ "a", "b", "c", "d" }) do r:Capture("Interface/AddOns/Drink/X.lua:1: boom" .. s, "") end
  eq(#env.printed, 3)
  st.quiet = true
  r:Capture("Interface/AddOns/Drink/Y.lua:1: other", "")
  eq(#env.printed, 3)
end)

test("snag: a player report in companion mode says it will be sent", function()
  local r, env = start({ env = { helper = helper() } })
  r:Report("Drink", "looks wrong")
  eq(env.copies[#env.copies].hint, "Saved. Snag Companion sends it after you log out or /reload.")
end)
```

In `tests/test_init.lua`, next to `"init: PLAYER_LOGIN reads the addon list again"`, add a test that firing PLAYER_LOGIN calls `OnLogin` (follow that test's existing fake-global setup).

- [ ] **Step 2: Run to see them fail**

Run: `lua tests/run.lua`
Expected: the new tests FAIL.

- [ ] **Step 3: Implement**

- `flush` returns early (keeping `pending`) when `self.env.isLoggedIn` exists and returns false, as it does in combat. It formats `LINE_COMPANION` when `self:companion() == "on"`, else `LINE`.
- `report` passes `COMPANION_SAVED` as the hint when `self:companion() == "on"`, else nil (today's hint).
- `Reporter:OnLogin()` wraps `discover` and `flush` in `self:guard`.
- Init.lua: `if ns.reporter then ns.reporter:OnLogin() end`.

- [ ] **Step 4: Run the tests**

Run: `lua tests/run.lua`
Expected: all pass, including every older chat-line test (the fake env is logged in by default).

- [ ] **Step 5: Commit**

```bash
git add Snag/Snag.lua Snag/Init.lua tests/test_snag.lua tests/test_init.lua
git commit -m "Companion mode: chat line and player-report hint; lines wait for login"
```

### Task 4: Status in /snag addons and /snag help, docs

**Files:**
- Modify: `Snag/Snag.lua` (new `Reporter:companionStatus()`; `listAddons`; the help branch of `runSlash`)
- Modify: `README.md` (For players), `CHANGELOG.md` (new top section `### Changes in 1.2.0`; the version number is set in the release PR)
- Test: `tests/test_snag.lua`

**Interfaces:**
- Consumes: `Reporter:companion()` (Task 2), `env.date(t)`.
- Produces: `Reporter:companionStatus() -> string|nil`, the status line (exact copy in Global Constraints), nil when no `SnagCompanion` global.

- [ ] **Step 1: Write the failing tests**

```lua
test("snag: addons and help show Snag Companion's status", function()
  local cases = {
    { helper(), "Snag Companion 0.1.0: on" },
    { helper({ sending = false }), "Snag Companion 0.1.0: sending is off" },
    { helper({ seen = 1764650000 - 4 * DAY }), "Snag Companion: not running (last seen at " .. (1764650000 - 4 * DAY) .. ")" },
  }
  for _, c in ipairs(cases) do
    for _, cmd in ipairs({ "addons", "help" }) do
      local r = start({ env = { helper = c[1] } })
      local said, say = sayer()
      r:HandleSlash(cmd, say)
      eq(said[#said], c[2], cmd)
    end
  end
end)

test("snag: no status line without Snag Companion", function()
  local r = start()
  local said, say = sayer()
  r:HandleSlash("addons", say)
  eq(#said, 1)
end)
```

(`fakeEnv`'s `env.date(t)` returns `"at " .. t`.)

- [ ] **Step 2: Run to see them fail**

Run: `lua tests/run.lua`
Expected: FAIL.

- [ ] **Step 3: Implement**

`companionStatus` maps the states of `companion()` to the three lines (`app` via `tostring`). `listAddons` and the help branch say it as a second line when non-nil.

README, under "For players", after the `/snag` table: a short paragraph. With the Snag Companion app installed, the chat line says the report goes out after you log out or /reload, and `/snag addons` shows whether the app is on. Leave the app's download link out (not public yet). CHANGELOG: "Keeps up to 50 saved reports; `/snag` copies the newest 5" and "Works with the Snag Companion app: no copy and paste when it's running".

- [ ] **Step 4: Run the tests**

Run: `lua tests/run.lua`
Expected: all pass.

- [ ] **Step 5: Commit and push**

```bash
git add Snag/Snag.lua tests/test_snag.lua README.md CHANGELOG.md
git commit -m "/snag addons and help show Snag Companion's status; docs"
git push
```

Then open a pull request `feat/companion-mode` → main. The release (`release/1.2.0` PR and tag) waits until the app can be tested against it in game.
