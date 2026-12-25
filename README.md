# Snag

<img src="https://raw.githubusercontent.com/Chris221/Snag/main/Images/icon.png" alt="Snag icon: a fishhook that has caught a green beetle" width="160">

Snag catches Lua errors in the addons that use it and gives you one report to paste at
[bugs.chrissiena.com](https://bugs.chrissiena.com), so the author hears about the bug.

Nothing is sent anywhere by the addon. Your character and realm names are taken out of every report.

## For players

The first time an addon hits an error in a session, one line appears in chat:

```
[Snag] Drink hit an error. Type /snag to copy the report.
```

| Command | What it does |
|---|---|
| `/snag` | Opens the copy box with the newest 5 saved reports, one per line (Snag keeps up to 50). Press Ctrl+C and paste them all at bugs.chrissiena.com, then click Clear so they aren't sent twice. Clear removes only the reports the box showed; type `/snag` again for the next ones. |
| `/snag report [addon]` | Opens a one-line box: say what went wrong and click Make report. The copy box then shows just that report. Without an addon name you pick one in the box. |
| `/snag addons` | Shows Snag's version and lists the addons that use it, with their versions. An installed addon that is turned off shows as "not loaded". |
| `/snag quiet` | Turns the chat lines off (or back on). Errors are still saved for `/snag`. |
| `/snag clear` | Empties the saved reports, all of them. |
| `/snag dev` | Dev mode: reports are marked as tests and never alert the author. |
| `/snag crash` | In dev mode, raises a test error. |
| `/snag help` | Shows Snag's version and lists the commands. |

At most one line per bug and three per session, and nothing during combat.

Want to see what went wrong before you paste? Click **Details** in the copy box. Each saved report
shows as readable text: the addon and version, how many times it happened and when, the error
message, and the first lines of the stack. Click **Report** to go back and copy.

### Without the pasting

[Snag Companion](https://bugs.chrissiena.com/app/download) is a small, free Windows app that sends your reports for you and
keeps your addons up to date. With it running, the chat line tells you the report is sent after you log out or `/reload`, so
there is nothing to copy and paste. `/snag addons` and `/snag help` show whether the app is on, sending is off, or it hasn't
run lately. If it hasn't run for a day, one line at login says so, at most once a day.

Without the app, everything works as above. The copy box mentions it once a session, and `/snag help` has a line about it.

### Report a problem

Something wrong but no error? `/snag report` (or an addon's own report button) asks what went wrong, then builds a report with your note and anything the addon adds about what it was doing. Paste it at bugs.chrissiena.com like an error report.

## For addon authors

Add two lines to every one of your addon's TOC files:

```
## OptionalDeps: Snag
## X-Snag: 1
```

Your addon still loads and works without Snag. With it, Snag catches errors from your addon's
own files (not its embedded `Libs/`) and blocked actions it causes. Each report carries your
addon's folder name and `## Version`. The site takes versions like `1.2.0`, `v1.2.0` or
`1.2.0-beta1`; from any other, Snag sends the number in it (`1.2a` goes as `1.2`), or `0`.

Players can also report a problem by hand. They type `/snag report YourAddon`, or you call
`SnagAPI.ReportProblem("YourAddon")` from a button or slash command. Snag asks for a one-line note
and shows a report to paste at the site. `SnagAPI.SetContext("YourAddon", fn)` registers a function
that returns a short string (plain lines, no player names) added to every player report for your addon (error reports don't carry it). It is capped at 4000 bytes and cut from the end, so put the summary line first. Not every addon supplies context: Drink and ZeldaLoot reports carry just the note.
Check `SnagAPI and SnagAPI.API` before calling either, since Snag may not be installed.

```lua
if SnagAPI and SnagAPI.API then
  SnagAPI.SetContext("YourAddon", function() return "mode=" .. YourAddon.mode end)
end
```

The site only takes reports from addons on its allowed list. Ask for access at
[bugs.chrissiena.com/request](https://bugs.chrissiena.com/request) and you can add your own addons.
On CurseForge, mark Snag as a Required Dependency so addon managers install it.

Once you have access, you can make your addon's bug list public at
`bugs.chrissiena.com/addon/YourAddon` and add a "bugs: N open" badge to your README. Only bugs
reported from more than one network appear there.

## Development

- Tests: `lua tests/run.lua`. CI runs them on Lua 5.4 and 5.1 (the game's).
- Build a zip: `npm install`, then `npm run build` (writes `build/`).
- Release: a `release/<version>` pull request, then an annotated tag `v<version>` on the merge
  commit. Steps in [CONTRIBUTING.md](https://github.com/Chris221/Snag/blob/main/CONTRIBUTING.md).
- `tests/fixtures/bug-groups.txt` must stay byte-identical with the site's copy in addon-bugs.
