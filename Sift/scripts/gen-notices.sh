#!/usr/bin/env bash
# Regenerates THIRD_PARTY_NOTICES.txt from a DuckDB source checkout at the pinned tag.
# libduckdb is the only third-party code Sift ships, and it carries other people's work
# inside it; this copies each of their licence files verbatim so nothing is retyped.
#
#   git clone --depth 1 --branch v<pin> https://github.com/duckdb/duckdb <dir>
#   ./scripts/gen-notices.sh <dir>
#
# Run it on every pin bump, then read the diff: a new third_party/ directory is a new credit.
set -euo pipefail
cd "$(dirname "$0")/.."

SRC="${1:?usage: gen-notices.sh <duckdb source checkout>}"
PIN="$(sed -n 's/^VERSION="\(.*\)"$/\1/p' scripts/fetch-duckdb.sh)"
TAG="$(git -C "$SRC" describe --tags --exact-match 2>/dev/null || true)"
if [ "$TAG" != "v${PIN}" ]; then
  echo "gen-notices: checkout is at '${TAG:-no tag}', the pin is v${PIN}" >&2
  exit 1
fi

OUT="THIRD_PARTY_NOTICES.txt"
RULE="================================================================================"

section() {  # title, where it comes from
  printf '\n%s\n%s\n%s\n%s\n\n' "$RULE" "$1" "$2" "$RULE"
}

{
  cat <<EOF
Sift: third-party notices

Sift's own code is MIT licensed (see LICENSE). The app ships one piece of
third-party software, the DuckDB library (libduckdb ${PIN}), exactly as the
DuckDB project builds and publishes it. That library contains the work of many
other people. Everything it carries is credited below, each with its licence
text copied unchanged from the DuckDB ${PIN} source.

Thank you to all of them.

Citing DuckDB (from its CITATION.cff):
  Mark Raasveldt and Hannes Muehleisen. DuckDB. https://github.com/duckdb/duckdb
EOF

  section "DuckDB" "https://github.com/duckdb/duckdb  (LICENSE)"
  cat "$SRC/LICENSE"

  section "ALP and ALP-RD compression (inside DuckDB)" \
    "src/include/duckdb/storage/compression/alp/algorithm/LICENSE"
  cat "$SRC/src/include/duckdb/storage/compression/alp/algorithm/LICENSE"

  section "Merge sort tree (inside DuckDB)" \
    "src/include/duckdb/execution/merge_sort_tree.hpp"
  # The licence is the comment block at the top of the header; print it without the '// '.
  sed -n '/^\/\/ MIT License Text:/,/^\/\/ SOFTWARE\.$/p' \
    "$SRC/src/include/duckdb/execution/merge_sort_tree.hpp" | sed 's|^// \{0,1\}||'

  section "robin-hood-hashing (hash seed constants inside DuckDB)" \
    "https://github.com/martinus/robin-hood-hashing  (LICENSE at 3.11.5)"
  cat <<'EOF'
MIT License

Copyright (c) 2018-2021 Martin Ankerl

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
EOF

  section "Apache Arrow nanoarrow and ADBC (inside DuckDB)" \
    "src/common/adbc, src/include/duckdb/common/adbc, src/include/duckdb/common/arrow/nanoarrow"
  cat <<'EOF'
Licensed to the Apache Software Foundation (ASF) under one or more contributor
license agreements. The ASF licenses these files under the Apache License,
Version 2.0. The full text of that licence appears below under "parquet".
EOF

  section "Unicode data (collations, calendars and time zones inside DuckDB)" \
    "extension/icu, generated from Unicode Consortium data, which redistributes the IANA time zone database"
  cat <<'EOF'
UNICODE LICENSE V3

COPYRIGHT AND PERMISSION NOTICE

Copyright © 1991-2026 Unicode, Inc.

NOTICE TO USER: Carefully read the following legal agreement. BY
DOWNLOADING, INSTALLING, COPYING OR OTHERWISE USING DATA FILES, AND/OR
SOFTWARE, YOU UNEQUIVOCALLY ACCEPT, AND AGREE TO BE BOUND BY, ALL OF THE
TERMS AND CONDITIONS OF THIS AGREEMENT. IF YOU DO NOT AGREE, DO NOT
DOWNLOAD, INSTALL, COPY, DISTRIBUTE OR USE THE DATA FILES OR SOFTWARE.

Permission is hereby granted, free of charge, to any person obtaining a
copy of data files and any associated documentation (the "Data Files") or
software and any associated documentation (the "Software") to deal in the
Data Files or Software without restriction, including without limitation
the rights to use, copy, modify, merge, publish, distribute, and/or sell
copies of the Data Files or Software, and to permit persons to whom the
Data Files or Software are furnished to do so, provided that either (a)
this copyright and permission notice appear with all copies of the Data
Files or Software, or (b) this copyright and permission notice appear in
associated Documentation.

THE DATA FILES AND SOFTWARE ARE PROVIDED "AS IS", WITHOUT WARRANTY OF ANY
KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT OF
THIRD PARTY RIGHTS.

IN NO EVENT SHALL THE COPYRIGHT HOLDER OR HOLDERS INCLUDED IN THIS NOTICE
BE LIABLE FOR ANY CLAIM, OR ANY SPECIAL INDIRECT OR CONSEQUENTIAL DAMAGES,
OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS,
WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION,
ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THE DATA
FILES OR SOFTWARE.

Except as contained in this notice, the name of a copyright holder shall
not be used in advertising or otherwise to promote the sale, use or other
dealings in these Data Files or Software without prior written
authorization of the copyright holder.

SPDX-License-Identifier: Unicode-3.0
EOF

  # Every library DuckDB vendors. A directory with no licence file stops the run: it is either
  # test-only (listed here) or a credit this file would silently miss.
  for dir in "$SRC"/third_party/*/; do
    name="$(basename "$dir")"
    case "$name" in
      catch|imdb) continue ;;  # test framework and benchmark data: not in libduckdb
    esac
    lic="$dir/LICENSE"
    [ -f "$lic" ] || lic="$dir/$name/LICENSE"
    if [ ! -f "$lic" ]; then
      echo "gen-notices: third_party/$name has no LICENSE; credit it by hand or skip it above" >&2
      exit 1
    fi
    section "$name (inside DuckDB)" "third_party/${lic#"$SRC"/third_party/}"
    cat "$lic"
    if [ -f "$dir/NOTICES" ]; then
      printf '\n-- NOTICES --\n\n'
      cat "$dir/NOTICES"
    fi
    printf '\n'
  done

  section "DuckDB extensions Sift can download when you ask" "Not part of the app"
  cat <<'EOF'
Sift does not ship these. When a file or a connection needs one, DuckDB
downloads it from extensions.duckdb.org after you approve, and it then lives
in DuckDB's own folder, not in Sift. Each is MIT licensed by the DuckDB
Foundation and has its own dependencies and notices in its repository:

  delta   https://github.com/duckdb/duckdb-delta   (Delta Lake tables; built on delta-kernel-rs, Apache-2.0)
  excel   https://github.com/duckdb/duckdb-excel   (.xlsx files)
  httpfs  https://github.com/duckdb/duckdb-httpfs  (https and S3)
  azure   https://github.com/duckdb/duckdb-azure   (Azure storage; built on the Azure SDK for C++, MIT)
EOF
} > "$OUT"

echo "wrote $OUT ($(wc -c < "$OUT" | tr -d ' ') bytes)"
