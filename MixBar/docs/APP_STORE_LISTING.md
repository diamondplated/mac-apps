# MixBar: Mac App Store listing

A draft of the text for MixBar's Mac App Store page, kept here so the listing has one
source of truth. Nothing here has been entered in App Store Connect: there is no app
record yet. Character counts are Apple's limits.

Change the listing by changing this file first.

## Fields

| Field | Value |
| --- | --- |
| Name (30) | MixBar |
| Subtitle (30) | A volume slider for every app |
| Version | `CFBundleShortVersionString` in `MixBar/Info.plist` |
| Bundle identifier | `dev.blumhardt.mixbar`, as `MixBar/build-app-store.sh` writes it. A default that follows ScreenWren's; it cannot change after the first upload, so it is Andrew's to confirm. |
| Primary category | Music |
| Secondary category | Utilities |
| Age rating | Not answered yet. The questions are the account holder's to answer. |
| Price | Not set. One-time purchase, no ads, no subscription, no in-app purchases (Andrew's rule for every app, 2026-12-15). The amount is his to pick. |
| Privacy label | Data Not Collected. |
| Copyright | The year, then the account holder's legal name as the Apple developer account shows it. |

## Keywords (100)

```
volume,mixer,audio,sound,per-app,mute,output,menu bar,control,boost,speaker,headphones
```

## Promotional text (170)

```
Turn the call up and the music down. MixBar gives each app its own volume, mute and output device, right in the menu bar.
```

## Description

```
macOS has one volume for everything. MixBar gives every app its own.

Click the sliders in the menu bar to see what is playing. Each app gets a volume from 0 to 200 percent, a mute button and a choice of output device, so a meeting can go to your headset while music stays on the speakers.

• Per-app volume, mute and output device
• Boost quiet apps up to 200 percent with a soft limiter, so nothing clips
• Remembers each app's setting and reapplies it next time
• Does nothing at all to an app left at 100 percent
• If MixBar quits, every app simply plays at its normal volume

MixBar listens to an app's sound only to play it back at the volume you chose. Nothing is recorded, stored or sent anywhere. macOS asks once for System Audio Recording access, which is how any app adjusts another app's sound.

Requires macOS 14.2 or later.
```

## Notes for App Review

```
Uses Core Audio process taps (AudioHardwareCreateProcessTap, macOS 14.2+). Audio is replayed in real time and never written to disk.
```

## Not proven yet

Every line of the description is written from the code and its tests. The store edition
has not run in the sandbox, so none of it has been seen working there. Run the list under
"Prove before the first upload" in `APP_STORE.md` before this text goes to review, and
change the words wherever the app does not match them.
