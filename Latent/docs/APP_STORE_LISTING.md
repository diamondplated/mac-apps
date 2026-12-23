# Latent: Mac App Store listing

A draft of the text for Latent's Mac App Store page, kept here so the listing has one
source of truth. Nothing here has been entered in App Store Connect: there is no app
record yet. Character counts are Apple's limits.

Change the listing by changing this file first.

## Fields

| Field | Value |
| --- | --- |
| Name (30) | Not picked. "Latent" is already an app on the store, so this edition needs another name. |
| Subtitle (30) | Folder-first photo viewer |
| Version | `CFBundleShortVersionString` of the built app, which `Latent/build-app-store.sh` reads |
| Bundle identifier | `dev.blumhardt.latent`, as `Latent/build-app-store.sh` writes it. A default that follows ScreenWren's; it cannot change after the first upload, so it is Andrew's to confirm. |
| Primary category | Photography |
| Age rating | Not answered yet. The questions are the account holder's to answer. |
| Price | Not set. One-time purchase, no ads, no subscription, no in-app purchases (Andrew's rule for every app, 2026-12-15). The amount is his to pick. |
| Privacy label | Data Not Collected. |
| Copyright | The year, then the account holder's legal name as the Apple developer account shows it. |

## Keywords (100)

```
photo,viewer,cull,raw,folder,browser,upscale,denoise,heic,avif,burst,gallery,image
```

## Promotional text (170)

```
Open a folder and start culling. No import, no library, no cloud. Your files stay exactly where you put them.
```

## Description

```
Most photo apps want to own your pictures. This one opens a folder.

Your folder structure is the organization. Nothing is imported, nothing is copied, and everything runs on your Mac.

• Keyboard culling with picks, rejects and colour labels, including a Vim keymap
• Burst grouping, so forty frames of one moment read as one
• RAW, HEIC, AVIF, JPEG XL, WebP and video, including MKV and AVI
• Map view from GPS data
• Local enhancement: upscale, denoise, artifact removal and sharpen, with live before and after and non-destructive sidecars
• Search your own photos by description, on device
• Share picked photos to devices you approve on your local network

No account, no subscription, no analytics.
```

## Not proven yet

Every line of the description is written from the code and its tests. The store edition
has not run in the sandbox, so none of it has been seen working there. Run the list under
"Prove before the first upload" in `APP_STORE.md` before this text goes to review, and
change the words wherever the app does not match them.

## Still open

The enhancement and search lines stay only if the models ship in the bundle. The store build now in main ships none, so as written today those two lines come out. Archives: say zip and tar only if archives are mentioned.
