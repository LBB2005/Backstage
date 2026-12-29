# Backstage

A Mac menu bar app that keeps apps opened by AI coding assistants from jumping in front of what you're doing.

When Claude Code, Codex, Cursor or Gemini builds and tests an app, its windows keep opening on top of yours. Backstage hides those windows and puts you back where you were. Your assistant's tests keep running.

## How fast it is

Measured on a real Electron app's Playwright tests, on one Mac, while it was in use:

| | Average time a test window is on screen |
|---|---|
| First version (9 windows) | 0.028 seconds |
| Version 0.9 (15 windows) | 0.0054 seconds |

You may see the first two windows a program opens. After that, Backstage opens them on a desktop you're not looking at and hides them there.

## What you need

- macOS 26 or later. It has only been tested on macOS 27.2.1 with Apple silicon.
- Xcode with Swift 6.2 or later, to build it.
- A second desktop in Mission Control, if you want windows to open out of sight. With only one, they are hidden as they open.

## Install

```bash
git clone https://github.com/LBB2005/Backstage.git
cd Backstage
scripts/install.sh
```

The script runs the tests, then installs the app in `/Applications` and a quiet stand-in for the `open` command in `~/.backstage/bin`. It adds that folder to your `PATH` in `~/.zprofile` and `~/.zshrc`. Restart any open assistants afterwards.

To remove all of it:

```bash
scripts/uninstall.sh
```

## Using it

Look for the masks in the menu bar. From there you can pause it, see what it sent back, mark a wrong guess and turn on Open at Login.

If it hides something you wanted, press Control-Option-Command-B to bring it back.

## What it leaves alone

- Apps you open yourself.
- Anything it isn't sure about. A missed window is better than undoing something you did.
- Everything, while a password field is active.

## Privacy

Backstage never connects to the internet. It doesn't record what you type, window titles, file names, web addresses or your screen. It keeps a list of app names and times on your Mac for 14 days.

## Limits

- Opening windows out of sight uses private parts of macOS, so a macOS update could break it. If they're missing, Backstage hides windows as they open instead.
- It recognises Claude Code, Codex, Cursor and Gemini, but the timings above are only from Claude Code.
- An app that brings itself to the front can still be visible for a moment.
- It is a convenience, not a security tool.

## Working on it

`swift test` runs the tests without showing anything on screen. [CLAUDE.md](CLAUDE.md) explains how the code is laid out and what was learned along the way.

## License

[MIT](LICENSE)
