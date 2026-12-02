# DesktopNames

Give your Mac's desktops (Spaces) real names. macOS only offers "Desktop 1", "Desktop 2" and so on.

- **In Mission Control:** your names replace "Desktop N". Click a name to edit it.
- **In the menu bar:** shows the name of the desktop you're on. Click it to rename any desktop.

## Install

You need macOS 27 and the Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/anujbajaj4/fixing_macos.git
fixing_macos/DesktopNames/build.sh
```

This builds `DesktopNames.app` into `~/Applications` and opens it. Then switch **DesktopNames** on in
System Settings ▸ Privacy & Security ▸ Accessibility. Without that, only the menu bar name works.
To start it with your Mac, choose **Open at Login** in its menu.

## Use

Open Mission Control and move the pointer to the top so the thumbnails appear, then click a name:

| Key | Does |
|---|---|
| Return | Save |
| Esc | Cancel |
| Return on an empty name | Back to "Desktop N" |

Closing Mission Control while you type also saves. To switch desktops, click the thumbnail, not the name.

## Good to know

- Until the thumbnails appear there is little room, so names over about 10 characters are cut short.
- A name belongs to its desktop. Delete the desktop and its name goes too.
- Not tested with external displays or in light mode (the labels are always dark).
- It relies on parts of macOS that Apple doesn't document, so an update to macOS can break it.

## How it works

Everything is in `main.swift`. The list of desktops comes from a private, read-only CoreGraphics call.
In macOS 27 Mission Control is drawn by WindowManager, which doesn't announce when it opens, so the app
checks for it 10 times a second, then follows the position of each "Desktop N" label through the
accessibility API and draws its own label on top. Mission Control keeps the keyboard to itself, so key
presses are caught with an event tap, only while a name is being edited. Nothing is logged or sent anywhere.

## Keeping the permission when you rebuild

macOS ties the Accessibility permission to the app's signature. Without a certificate, each rebuild counts
as a new app and you have to switch it on again. To avoid that, make a certificate once: Keychain Access ▸
Certificate Assistant ▸ Create a Certificate, name it `DesktopNames Local Signing`, type **Code Signing**.
`build.sh` uses it if it's there.

## Uninstall

Turn off **Open at Login** and quit it from its menu, then:

```bash
rm -rf ~/Applications/DesktopNames.app
defaults delete local.desktopnames
tccutil reset Accessibility local.desktopnames
```
