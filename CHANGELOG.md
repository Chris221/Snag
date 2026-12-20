# [Snag](https://www.curseforge.com/wow/addons/snag)

## Changes
### Changes in 1.2.0
- Keeps up to 50 saved reports; `/snag` copies the newest 5
- Works with the Snag Companion app: no copy and paste when it's running. `/snag addons` and `/snag help` show whether it is on

### Changes in 1.1.0
- Report a problem by hand: `/snag report`, or an addon's own report button
- For authors: `SnagAPI.ReportProblem` opens the report box and `SnagAPI.SetContext` adds your own summary to player reports (see the README)

### Changes in 1.0.4
- Marked as up to date for retail 12.2.0

### Changes in 1.0.3
- `/snag addons` shows Snag's version and lists the addons that use it, with their versions
- `/snag help` shows Snag's version and lists the commands
- The copy box has a Details button: it shows each saved report as readable, colored text (addon, version, count, time, message and stack). Report switches back to copy
- The copy box is a little larger

### Changes in 1.0.2
- Reports now go to bugs.chrissiena.com, the bug site's new address. chrissiena.com/bugs still works and sends you there

### Changes in 1.0.1
- The copy box has a Clear button: after you paste your reports at chrissiena.com/bugs, click it so they aren't sent again. Pressing Ctrl+C in the box now points at it
- Snag's name is colored in the addon list and in chat

### Changes in 1.0.0
- First release. Snag catches errors in addons that use it (Drink, ZeldaLoot Classic), says so once in chat, and `/snag` copies every saved report at once to paste at chrissiena.com/bugs
- `/snag quiet` turns the chat line off; `/snag clear` empties the saved reports
- Works on Retail, WoW Forever, Mists, Cata, Wrath, TBC and Vanilla
