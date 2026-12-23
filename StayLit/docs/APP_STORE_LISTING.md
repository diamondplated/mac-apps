# StayLit: Mac App Store listing

A draft of the text for StayLit's Mac App Store page, kept here so the listing has one
source of truth. Nothing here has been entered in App Store Connect: there is no app
record yet. Character counts are Apple's limits.

Change the listing by changing this file first.

## Fields

| Field | Value |
| --- | --- |
| Name (30) | StayLit |
| Subtitle (30) | Awake only while it matters |
| Version | `CFBundleShortVersionString` in `StayLit/Info.plist` |
| Bundle identifier | `dev.blumhardt.staylit`, as `StayLit/build-app-store.sh` writes it. A default that follows ScreenWren's; it cannot change after the first upload, so it is Andrew's to confirm. |
| Primary category | Utilities |
| Secondary category | Productivity |
| Age rating | Not answered yet. The questions are the account holder's to answer. |
| Price | Not set. One-time purchase, no ads, no subscription, no in-app purchases (Andrew's rule for every app, 2026-12-15). The amount is his to pick. |
| Privacy label | Data Not Collected. |
| Copyright | The year, then the account holder's legal name as the Apple developer account shows it. |

## Keywords (100)

```
keep awake,caffeine,sleep,prevent sleep,no sleep,awake,menu bar,insomnia,display,timer,battery
```

## Promotional text (170)

```
Keep your Mac awake for a set time, until you say stop, or only while the apps you choose are running. It lets go the moment there is no reason left.
```

## Description

```
StayLit is a small menu bar app that keeps your Mac from going to sleep, and stops as soon as it no longer needs to.

• Keep Awake: one switch, on until you turn it off.
• Keep Awake For: 30 minutes, 1 hour or 2 hours, then it ends by itself.
• Awake while an app runs: pick the apps that matter, such as an export, a download or a build. The Mac stays awake while any of them is open and goes back to normal when the last one quits.
• Keep the display on too, or let the screen sleep while the Mac keeps working.

The menu's first line always says what is happening and why, like "Awake for 42 more minutes" or "Awake while Xcode is running". The cup in the menu bar is full while the Mac is being kept awake.

It never gets stuck. On battery below 20 percent the switch and the timer turn themselves off and the menu says so. Closing the lid or choosing Sleep still sleeps the Mac. Quitting StayLit releases everything.

No account, no analytics, no network use, no access to your files, and it asks for no permissions.

Requires macOS 14 or later.
```

## Notes for App Review

```
StayLit is a menu bar app with no Dock icon. Its settings window opens on the first launch and from Settings in its menu. It holds one standard power assertion while a reason to stay awake is active. It uses only the App Sandbox entitlement.
```

## Not proven yet

Every line of the description is written from the code and its tests. The store edition
has not run in the sandbox, so none of it has been seen working there. Run the list under
"Prove before the first upload" in `APP_STORE.md` before this text goes to review, and
change the words wherever the app does not match them.

## Still open

The name (a web search on Dec 15 showed no App Store app called StayLit, with KeepLit and Vigil as the nearest names; only App Store Connect can confirm it is free), the keyword "caffeine" (it is also another app's name, drop it if you would rather not lean on it), and every line above describes behaviour that has not run in the sandbox yet. The store edition has no brightness or volume keys, so the listing must not mention them.
