# Sift Privacy

Sift opens data files on your Mac and shows you what is in them. It has no account system,
advertising SDK, analytics SDK, telemetry endpoint, update check or cloud service of its own, and
it collects nothing about you or your files.

There are two editions, and they differ in one way that matters here: the Mac App Store edition
cannot use the network at all.

## The Mac App Store edition

The store edition runs in the macOS App Sandbox with two permissions: the sandbox itself, and
read and write access to the files and folders you pick. It has no network permission, so it
cannot send your data anywhere and cannot download anything. Its privacy manifest declares no
tracking and no collected data.

| Data | Why it is used | Where it goes | Lifetime |
| --- | --- | --- | --- |
| The files and folders you open | Show, filter, sort, query and profile them | Read in place on your Mac | Sift does not change a file you open |
| A working copy of a large CSV or JSON file | Make sorting and aggregates fast | A private store inside Sift's own sandbox container | Listed in **Staged Data**, where you can clear it; ages out after 14 days and is capped at 20 GB |
| Recent files | Offer them in **File → Open Recent** | The recent documents list macOS keeps for Sift | Until you clear the menu or remove the app's data |
| Window size and position | Reopen the window where you left it | Sift's macOS preferences | Until reset or the app's data is removed |
| Rating prompt count | Ask for an App Store rating once | Four values in Sift's macOS preferences: how many files were opened, the first day, whether a later day was seen, and whether Sift asked | Until the app's data is removed |
| What you export or copy | Write the file you asked for, or put the cells you copied on the clipboard | The destination you choose, or the macOS clipboard | Depends on the destination |

The rating prompt keeps no file names and no paths. The rating sheet itself is drawn by macOS, and
a rating or review you choose to leave goes to Apple under Apple's terms, not through Sift.

The Quick Look extension reads the one file macOS hands it, to draw the preview, and keeps
nothing.

## The direct edition

The edition you build from source or install with Homebrew is not sandboxed. It behaves the same
way until you ask for more:

- It reaches nothing on the network until you ask it to. Opening an Excel workbook or a Delta
  table for the first time asks before it downloads the DuckDB extension that reads it. The
  download fetches the extension only; your file is not uploaded.
- Saving a connection in **Data → Connections…** lets Sift read `https://`, `s3://`, `az://` and
  `abfss://` locations from the next launch. Requests then go to the hosts you name, with the
  credential you saved. The credential is stored in your macOS Keychain, never in Sift's own
  files. A copy of a downloaded file is kept in Sift's folder in your home directory.
- It never asks for an App Store rating and keeps no count for one.

[SECURITY.md](SECURITY.md) describes the remote switch, what it trades away and how to turn it
off.

## What Sift does not do

Sift does not send your data, file names, queries or usage to the developer or to anyone else. It
has no crash reporter of its own. macOS may offer to send Apple a crash report under your own
system settings.

Removing staged data or deleting the app's data is ordinary file deletion, not a claim of
forensic secure erasure.

## Changes and questions

Privacy-affecting changes are called out in pull requests. For a question, open an issue on this
repository. For a suspected security problem, follow [SECURITY.md](SECURITY.md) instead of
posting sensitive data in a public issue.
