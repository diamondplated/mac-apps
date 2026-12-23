# RightHere: Mac App Store listing

A draft of the text for RightHere's Mac App Store page, kept here so the listing has one
source of truth. Nothing here has been entered in App Store Connect: there is no app
record yet. Character counts are Apple's limits.

Change the listing by changing this file first.

## Fields

| Field | Value |
| --- | --- |
| Name (30) | RightHere |
| Subtitle (30) | New File, right in Finder |
| Version | `CFBundleShortVersionString` in `RightHere/Info.plist` |
| Bundle identifier | `dev.blumhardt.righthere`, as `RightHere/build-app-store.sh` writes it. A default that follows ScreenWren's; it cannot change after the first upload, so it is Andrew's to confirm. |
| Primary category | Utilities |
| Secondary category | Productivity |
| Age rating | Not answered yet. The questions are the account holder's to answer. |
| Price | Not set. One-time purchase, no ads, no subscription, no in-app purchases (Andrew's rule for every app, 2026-12-15). The amount is his to pick. |
| Privacy label | Data Not Collected. |
| Copyright | The year, then the account holder's legal name as the Apple developer account shows it. |

## Keywords (100)

```
finder,new file,right click,context menu,terminal,copy path,create,txt,markdown,iterm,extension
```

## Promotional text (170)

```
Finder's missing right-click items. Make a new file where you are, open a terminal in that folder, or copy its path, without leaving Finder.
```

## Description

```
Finder can make a new folder, but not a new file. RightHere adds the three things that are missing from its right-click menu.

• New File: an empty text, Markdown or any other type of file, created in the folder you are looking at and selected so you can name it. It never overwrites anything.
• Open Terminal Here: the folder opens in Terminal, iTerm, Ghostty, Warp, kitty, WezTerm or Alacritty, whichever you choose.
• Copy Path: the full path of what you selected, or of the folder itself.

Choose which items show and which file types New File offers. The same three items are available from a Finder toolbar button.

You decide where RightHere works. Add your home folder, a project folder or an external drive in the app, and the items appear there and in everything inside. RightHere cannot touch any folder you have not added.

No account, no analytics, no network use. The only thing RightHere ever does to your files is create an empty one when you ask.

Requires macOS 14 or later.
```

## Notes for App Review

```
The Finder Sync extension adds contextual menu items and a toolbar button only. It sets no badges and registers only the folders the user adds in the app through a standard open panel. The app must be opened once to add a folder and to switch the extension on in System Settings.
```

## Not proven yet

Every line of the description is written from the code and its tests. The store edition
has not run in the sandbox, so none of it has been seen working there. Run the list under
"Prove before the first upload" in `APP_STORE.md` before this text goes to review, and
change the words wherever the app does not match them.

## Still open

The name (README calls it a working title; not checked against the store), and every line above describes behaviour that has not run in the sandbox yet.
