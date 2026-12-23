# LinkRoutes: Mac App Store listing

A draft of the text for LinkRoutes's Mac App Store page, kept here so the listing has one
source of truth. Nothing here has been entered in App Store Connect: there is no app
record yet. Character counts are Apple's limits.

Change the listing by changing this file first.

## Fields

| Field | Value |
| --- | --- |
| Name (30) | LinkRoutes |
| Subtitle (30) | Each link in the right browser |
| Version | `CFBundleShortVersionString` in `LinkRoutes/Info.plist` |
| Bundle identifier | `dev.blumhardt.linkroutes`, as `LinkRoutes/build-app-store.sh` writes it. A default that follows ScreenWren's; it cannot change after the first upload, so it is Andrew's to confirm. |
| Primary category | Utilities |
| Secondary category | Productivity |
| Age rating | Not answered yet. The questions are the account holder's to answer. |
| Price | Not set. One-time purchase, no ads, no subscription, no in-app purchases (Andrew's rule for every app, 2026-12-15). The amount is his to pick. |
| Privacy label | Data Not Collected. |
| Copyright | The year, then the account holder's legal name as the Apple developer account shows it. |

## Keywords (100)

```
browser,default browser,link,router,chooser,picker,url,slack,tracking,utm,rules,redirect,open with
```

## Promotional text (170)

```
Make LinkRoutes your default browser and every link you click opens in the browser your rules choose: by website, or by the app you clicked it in.
```

## Description

```
LinkRoutes is a small menu bar app that sits between a link and your browsers. You make it the default browser, and it hands each link to the browser you picked for it. It never shows a page itself.

• Rules by website: work sites in one browser, everything else in another. Subdomains can be included.
• Rules by app: every link clicked in Slack, Mail or Messages goes to the browser you choose, for one site or for all of them.
• The first rule that matches wins, and you set the order.
• Link cleaning: tracking parameters such as utm_source and fbclid are removed before the link opens. Optionally, wrapped links such as Outlook Safe Links open their real destination.
• A fallback browser takes every link no rule matches.

If a rule's browser is gone, the link goes to the next matching rule or the fallback, and LinkRoutes tells you when it cannot open a link at all.

LinkRoutes never loads a link, never records where you go and keeps no history. No account, no analytics, no network use, no access to your files.

Works with Safari, Chrome, Edge, Brave, Firefox, Arc, Vivaldi, Opera, Orion, Zen and Chromium. Requires macOS 14 or later.
```

## Notes for App Review

```
LinkRoutes is a menu bar app with no Dock icon. Its settings window opens on the first launch and from Settings in its menu. It registers for the http and https schemes and becomes the default browser only when the user chooses Make Default Browser and confirms the system prompt. It passes each link to an installed browser through NSWorkspace and makes no network connections. It uses only the App Sandbox entitlement.
```

## Not proven yet

Every line of the description is written from the code and its tests. The store edition
has not run in the sandbox, so none of it has been seen working there. Run the list under
"Prove before the first upload" in `APP_STORE.md` before this text goes to review, and
change the words wherever the app does not match them.

## Still open

The name (a web search on Dec 15 showed no App Store app called LinkRoutes, with Open Link Pro, AltBrowse, Relinker and Proxly as the nearest ones; only App Store Connect can confirm it is free), the identifier, and every line above describes behaviour that has not run in the sandbox yet. The store edition has no browser profiles and no file rules, so the listing must not mention either. Before this text is used, check the browser list against a sandboxed build: one that the sandbox cannot see has to come off it.
