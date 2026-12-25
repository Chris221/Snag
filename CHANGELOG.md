# [Snag](https://www.curseforge.com/wow/addons/snag)

## Changes
### Changes in 1.3.1
- WoW Forever: your character's surname is now taken out of reports too. Reports saved by an older version can still hold it: `/snag clear` empties them
- Clear in the copy box removes only the reports it showed, and says how many are still saved. `/snag clear` still empties them all
- Escape closes the copy box in Details too
- A character name inside a longer word no longer garbles the report ("On" in "SetOnEvent")
- Reports keep the time the error happened, and turning `/snag dev` on or off no longer changes whether an earlier error counts as a test
- Reports with a very long stack, or from an addon with an unusual version number, are no longer refused by the site
- With an older BugGrabber, errors from the last few seconds are no longer missed by `/snag` or lost on `/reload`
- `/snag quiet` also stops the line about Snag Companion that waits for a fight to end
- For authors: `SnagAPI.ReportProblem` can be used directly as a button's click handler

### Changes in 1.3.0
- Works with [Snag Companion](https://bugs.chrissiena.com/app/download), a free Windows app that sends your reports for you: nothing to copy and paste while it runs. `/snag addons` and `/snag help` show whether it is on
- If you have the app and it hasn't run for a day, one line at login says so, at most once a day
- The copy box and `/snag help` mention the app if you don't have it. Nothing pops up, and the chat lines about errors stay as they were

### Changes in 1.2.0
- Keeps up to 50 saved reports; `/snag` copies the newest 5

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
