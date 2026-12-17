# Sift: Mac App Store listing

The text that goes on Sift's Mac App Store page, kept here so the listing has one
source of truth. Each field is exactly what is entered in App Store Connect, with
nothing added or trimmed. Character counts are Apple's limits.

Change the listing by changing this file first.

## Fields

| Field | Value |
| --- | --- |
| Name (30) | Sift: CSV & Parquet Viewer |
| Subtitle (30) | Open huge data files, run SQL |
| Version | The version in `Sift/VERSION` |
| Primary category | Developer Tools |
| Secondary category | Productivity |
| Age rating | 4+. Every content question answers None or No. |
| Price | Free (Andrew's pick, 2026-12-16). United States is the base storefront. No in-app purchases, no subscription. The listing never says "free", so a price can come later without rewriting it. |
| Copyright | The year, then the account holder's legal name as the Apple developer account shows it. |

## Keywords (100)

Nothing here repeats a word from the name or the subtitle, because Apple already
searches those.

```
json,tsv,large,big,query,table,explorer,reader,filter,profile,convert,export,quick look,duckdb,gzip
```

## Promotional text (170)

```
Open a file too big for a spreadsheet and see what's in it. Column profiles, filters and SQL on CSV, Parquet and JSON. No ads, no account, no tracking.
```

## Description

```
Someone sends you a data file. It is 4 GB, and nothing on your Mac will open it.

Sift will. Drop the file on the window and you are looking at the rows, the columns and what is in them. Nothing is imported, copied or loaded into memory, so a huge file opens about as fast as a small one.

WHAT IT OPENS
• CSV and TSV, with the delimiter, header and column types worked out for you
• Parquet, with the exact row count the moment it opens
• JSON and NDJSON
• Compressed CSV (gzip and zstd)
• A whole folder of files as one table

WHAT YOU GET
• A fast grid that scrolls through millions of rows
• The schema, and a profile of every column
• The top values in any column, with counts and share of rows. Click one to filter.
• Sort and filter from the column header
• A SQL box for any SELECT against the open file. It cannot change your data.
• Export the rows you filtered to a new file
• Copy the current view as pandas, Polars, DuckDB or SQL, filters and sort included
• Quick Look: select a data file in Finder, press Space, and see a table

HONEST ABOUT YOUR DATA
• NULL, an empty value and the text N/A stay three different things, shown and counted separately
• Rows the parser had to skip are counted and shown to you, not dropped quietly
• Big integers and decimals are shown exactly. 10.50 stays 10.50.

PRIVATE BY DESIGN
No account. No telemetry. No analytics. No ads. Your files never leave your Mac.

NO STRINGS
No subscription, no in-app purchases.

Powered by DuckDB. Sift is open source.
```

## Not proven yet

The description makes three claims that nobody has timed on a real file: that a
4 GB file opens, that a huge file opens about as fast as a small one, and that a
Parquet file shows its exact row count the moment it opens. Time them on a Mac
before the listing goes to review. If the app does not match the words, the words
change.

## Left for the account holder

These are statements or agreements, so they are not filled in from this file:
the export compliance (encryption) answer, the App Privacy answers, the Paid Apps
Agreement with its tax and banking forms, and sending the version to review.
