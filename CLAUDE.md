# Backstage

## What this is
A Mac menu bar app that keeps apps opened by AI coding assistants (Claude, Codex, Cursor, Gemini and others) from jumping in front of what the person is doing.

## Goals
- Step 1 (built): a quiet stand-in for `open`, plus an app that only watches and lists what it would have sent back.
- Step 2: the person checks the list and marks wrong guesses, which get fixed.
- Step 3 (built): hides windows that programs run by an assistant open on top, and puts the person back when an assistant's app jumps up. Pause is in the menu; undo is Control-Option-Command-B.

## Stack
Swift package, AppKit, no third-party code. macOS 26 or later.
- `Sources/BackstageCore`: the rules, with no screen access. `Judge.swift` decides (`decideAtOnce` for clear cases, `decide` after a short wait), `ReturnLimits.swift` stops a tug of war, `OpenPlan.swift` reads `open` commands.
- `Sources/BackstageOpen`: the stand-in, installed as `~/.backstage/bin/open`.
- `Sources/Backstage`: the menu bar app. `Watcher.swift` watches, `StatusMenu.swift` is the menu, `LoginItem.swift` is Open at Login, `Switcher.swift` brings apps forward, `Windows.swift` finds which apps have a window on screen, `Desktops.swift` opens windows on another desktop, `Shortcut.swift` is undo.

## How to run
- Test: `swift test` (nothing appears on screen)
- Install or update: `scripts/install.sh`
- Remove everything: `scripts/uninstall.sh`

## Notes for Claude
- Test windows (Electron, Playwright) are run directly, not through `open`, and often close within a second. Most (1,213 of 1,217 on 2026-12-28) open on top without their app ever coming forward, and macOS announces nothing, so `Watcher.checkWindows` looks for them every 2 ms while a new one is starting.
- A program that has opened quietly twice in a row (`OpeningHabits`) gets sent to a desktop that isn't showing before its window is drawn, is hidden there, then comes home hidden (`Desktops.swift`). It is never seen. This needs a second desktop and uses private SkyLight functions. If they are missing or refuse, windows are hidden as they open instead. No Dock or desktop setting changes.
- macOS follows an app that takes over to its desktop, if it has a window up there. Test apps mostly take over 45 to 66 ms before their window is drawn, so one that does comes home at once, is hidden, and is sent away again before the window appears. One that takes over with its window already up needs 20 quiet openings to be trusted again. Whether the person's screen could still slide for a moment then has not been seen on a real screen.
- A hidden app that makes another window is treated like a new one (`lookForMoreWindows`).
- A window that opens on a desktop out of view, as they do while the person is in a full-screen app, is hidden there too.
- Assistants start dozens of small programs a minute that never show a window. Only ordinary apps get a close look, and the full window list (2.6 ms) is only read when a window has come or gone.
- Measured on a real Electron app's window tests with the Mac unlocked (2026-12-28): 0.028 s on screen on average in v0.5, 0.0054 s in v0.9 (15 windows, only the first two seen, while Backstage learned the program). A later round on the same run of v0.9 had 8 timed windows, none seen. No test app took over in either round, so v0.9 has not been timed against a takeover on a real screen.
- Timings taken while the Mac is locked don't count: macOS lets nothing take over then, and the lock screen counts as a password field.
- Hiding (`NSRunningApplication.hide`) needs no permission, takes 7 to 30 ms because the app has to do it itself, and Playwright tests pass while hidden. Asking every few milliseconds makes it much slower. Its return value is wrong, so check the window list instead. An app that shows another window unhides itself.
- Only programs an assistant ran itself, that started while Backstage was watching, are hidden. Never anything the person opened.
- If it isn't sure, it does nothing. A missed jump is better than undoing something the person did.
- Never record typing, window titles, web addresses, file names or the screen. The window list is only read for owner, layer and transparency. The watch list holds app names and times only.
- Open at Login lives in macOS, not in a file of ours. The scripts change it with `Backstage --open-at-login on|off|status`, which never reaches the running app.
- No internet access, and no way for other apps to give it commands. Hints from the stand-in can only change a label.
- Never open test windows on the person's screen without asking. Use the invisible app in `Tests/InvisibleApp`.
- macOS 27 reports clicks and keys up to half a second late, which is why `Judge.decide` waits. `decideAtOnce` only skips the wait when no late report could change the answer much.
- Signed with the Developer ID on this Mac. Never give an ad hoc copy (`BACKSTAGE_SIGN=-`) the Device Control permission.
- `Switcher` tries two ways that need no permission first. The menu only asks for Device Control and Data Access (macOS 27's name for Accessibility) if macOS refuses both.
- To see how each switch went: `/usr/bin/log show --last 1h --predicate 'subsystem == "com.liamblackshawbrown.Backstage"'`
- The design research is in `research_notes/Building Backstage safely/`. It and `reports/` describe Liam's own Mac, so they stay out of the public repo.
- This repo is public. Don't name private projects in it.
- Keep secrets in .env; never commit API keys.
