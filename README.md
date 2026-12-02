# Mission Control Fixed

[![Downloads](https://img.shields.io/github/downloads/anujbajaj4/fixing_macos/total?label=downloads)](https://github.com/anujbajaj4/fixing_macos/tree/stats)
[![Website](https://img.shields.io/badge/website-anujbajaj4.github.io%2Ffixing__macos-0A7AFF)](https://anujbajaj4.github.io/fixing_macos/)

Control windows right from **Mission Control** on your Mac. Open Mission Control and every window gets
its own buttons in the corner of its title bar, in Apple's colours: close, minimize, full screen, and zoom.
On macOS 27 you can also **name your desktops**, instead of "Desktop 1, 2, 3".

(Up to version 1.5.1 this app was called MC Close.)

## Windows

| Button | Does | Shortcut |
|---|---|---|
| 🔴 ✕ | Close the window | ⌘W |
| 🟡 − | Minimize it | ⌘M |
| 🟢 ⤢ | Full screen (its own space) | ⌃⌘F |
| ⚪️ + | Zoom: fill the screen in place, like Option-clicking the green button (which also works). Again to restore. | ⌥⌘F |
| | Hide the app | ⌘H |
| | Quit the app | ⌘Q |

Shortcuts only act while Mission Control is open and the pointer is on a window. Everywhere else, your keys
work as usual.

## Desktop names (macOS 27)

Move the pointer to the top of Mission Control, click a desktop's name and type. Return saves, Esc cancels,
closing Mission Control saves, and an empty name goes back to "Desktop 1". Clicking a thumbnail still switches
desktops. Names stay with their desktop when you reorder them.

The menu bar shows the current desktop's name instead of an icon; click it for the menu, where
**Rename Desktop** does the same. Both can be switched off in **Settings ▸ Desktops**.

## About

Mission Control Fixed is a small menu-bar app. It's free, needs no Apple Developer account, and works on
macOS 13 (Ventura) or later, on both Apple silicon and Intel Macs.

## Install

Paste this into Terminal:

```bash
curl -fsSL https://anujbajaj4.github.io/fixing_macos/install.sh | bash
```

It downloads the app from the latest release, puts it in Applications and opens it. No password needed.
If your network can't reach GitHub's download server, it uses the mirror on GitHub Pages instead.
The same installer is also attached to each release:
`curl -fsSL https://github.com/anujbajaj4/fixing_macos/releases/latest/download/install.sh | bash`
Then, in the window that opens, click **Open Accessibility Settings** and switch **Mission Control Fixed** on.

Prefer to download? Get **MCClose.dmg** from the [latest release](https://github.com/anujbajaj4/fixing_macos/releases/latest)
and drag Mission Control Fixed to Applications. macOS will say it "could not verify" the app because it isn't
notarized by Apple: click **Done**, then System Settings ▸ Privacy & Security ▸ **Open Anyway**.

## How it works

| Part | File | What it does |
|---|---|---|
| Spotting Mission Control | `Sources/MCClose/MissionControlWatcher.swift` | The Dock draws Mission Control and posts accessibility notifications when it opens and closes. Mission Control Fixed listens for them and does nothing in between. |
| Finding the window | `Sources/MCClose/WindowCloser.swift`, `Sources/Core/Core.swift` | Asks the Dock for Mission Control's window thumbnails (macOS's "what's under the pointer" sees through them), reads the title of the one under the pointer and finds the one real window with that title. Two windows with the same title: it does nothing rather than guess. |
| Shortcuts and clicks | `Sources/MCClose/KeyTap.swift` | An event tap that, only while Mission Control is open, handles the shortcuts when the pointer is on a window, and catches clicks on the buttons (Mission Control would otherwise take them). Everything else passes through. |
| Buttons | `Sources/MCClose/WindowButtonsOverlay.swift` | A click-through layer per screen that draws close, minimize, full screen and zoom in the corner of every thumbnail, Apple-style; symbols show on hover. |
| Desktop names | `Sources/MCClose/DesktopNames.swift` | Covers "Desktop N" in Mission Control with a small label holding your name. Reads the list of desktops with macOS's private, read-only calls (there's no public way); names are kept by each desktop's ID in the app's own settings. While you edit, key presses go to the name only. |
| Acting on the window | `Sources/MCClose/WindowCloser.swift` | Presses the window's own buttons, sets minimized/full screen, resizes for zoom, or hides/quits the app. |
| Menu, welcome window, updates | `Sources/MCClose/MCCloseApp.swift` | Menu-bar icon, first-run setup, Start at Login, a once-a-month update check against GitHub releases. |

Privacy: Mission Control Fixed needs Accessibility permission to see Mission Control and press close buttons.
It contacts nothing except GitHub, once a month, to check for a new version, and sends nothing about you.

## If something doesn't work

Open the log from the menu (**Open Log**), or in Terminal:

```bash
tail -30 ~/Library/Logs/MCClose.log
```

The log records what the Dock reported and what Mission Control Fixed found under the pointer. Window titles are
left out (shown as `<12 chars>`). To include them while you debug, run this, then quit and reopen Mission Control Fixed:

```bash
defaults write io.github.anujbajaj4.MCClose VerboseLog -bool YES
```

- **Nothing happens after an update or rebuild.** Each build has a new signature, so macOS's old
  permission no longer applies. Choose **Set Up… ▸ Reset Permission** in the menu and switch Mission Control Fixed on again.
- **No "Dock says AXExposeShowAllWindows" lines when you open Mission Control.** Your macOS version
  doesn't send these notifications (a user's macOS 27 didn't). Mission Control Fixed then notices Mission Control
  from the Dock's layout instead and logs "Dock layout shows Mission Control". If neither appears,
  choose **Diagnose Mission Control…** in the menu, follow the steps, and send the log: it records what
  your Mac's Dock shows in Mission Control (window titles left out).
- **"pointer … is not on any of the 0 window thumbnails".** This macOS shows Mission Control's
  thumbnails differently from macOS 15. Open Accessibility Inspector (Xcode ▸ Open Developer Tool),
  open Mission Control and look at what the Dock shows.
- **"no unique window found".** The thumbnail's title didn't match exactly one window. With verbose
  logging on, the log shows both titles.
- **The buttons never appear but the shortcuts work.** You can switch the buttons off with
  **Show Window Buttons** in the menu and keep using the shortcuts.
- **A window with unsaved changes doesn't close.** The app's "Save changes?" sheet is waiting for you.

## Build it yourself

You need a Mac with the Command Line Tools (`xcode-select --install`). Xcode itself isn't required.

```bash
scripts/build.sh --test
```

This runs the logic tests, then makes `build/Mission Control Fixed.app` and `build/MCClose.dmg` (universal, ad-hoc signed).
To install your build the same way users do:

```bash
MCCLOSE_DMG_URL="file://$PWD/build/MCClose.dmg" bash < install.sh
```

The program inside, its bundle ID, the log and the .dmg are still called `MCClose`, so updates from MC Close keep
their settings and permission.

The installer tests run anywhere, Linux included: `bash Tests/install_test.sh`.

## Signing (keeps the Accessibility permission across updates)

macOS remembers the Accessibility permission per code signature. Releases are signed with one
long-lived, self-made certificate ("MC Close Signing"), so every version looks like the same app
and keeps the permission. No Apple Developer account is needed. CI loads it from two repository
secrets, `MCCLOSE_SIGNING_P12` (the .p12, base64) and `MCCLOSE_SIGNING_PASSWORD`, with
`scripts/ci_signing.sh`. Without them, builds are signed ad hoc, and the installer then resets the
permission on update so macOS asks again. Keep the .p12 private and never commit it.

## Website

`site/` is the website (one hand-written page, plus `llms.txt`, `robots.txt` and `sitemap.xml`). The
**Pages** workflow publishes it to https://anujbajaj4.github.io/fixing_macos/ together with a mirror of the
installer and the latest .dmg; the Release workflow refreshes it.

## Download numbers

GitHub counts each download of the .dmg: every install or update (Terminal command, in-app updater or
browser) is one. The **Download stats** workflow records the counts once a day on the
[`stats` branch](https://github.com/anujbajaj4/fixing_macos/tree/stats): a summary with totals, change over
a day and a week and a per-version table, plus the raw `downloads.csv`. Run it from the Actions tab for an
update now. For the exact count this minute:

```bash
gh api repos/anujbajaj4/fixing_macos/releases --jq '[.[].assets[] | select(.name=="MCClose.dmg") | .download_count] | add'
```

## Releasing

1. Bump `VERSION` and update `.github/release-notes.md`.
2. Run the **Release** workflow from the Actions tab. It tests, builds, and publishes `v<VERSION>` with
   `MCClose.dmg` and `install.sh` attached, then refreshes the download page and mirror on GitHub Pages
   (one-time setup: Settings ▸ Pages ▸ Source: **GitHub Actions**). Installed copies will offer the update within a month,
   or straight away from **Check for Updates**.

## Uninstall

Quit Mission Control Fixed from its menu, then:

```bash
rm -rf "/Applications/Mission Control Fixed.app" ~/Library/Logs/MCClose*.log
```

```bash
tccutil reset Accessibility io.github.anujbajaj4.MCClose
```

## Licence

MIT. See [LICENSE](LICENSE).
