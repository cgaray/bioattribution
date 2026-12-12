#!/usr/bin/env bash
# Prints the CHANGELOG.md section for one version, without its heading.
#
#   release/release_notes.sh <version> [changelog]
#
# Exits 1 if CHANGELOG.md has no "## [<version>]" heading or the section is empty.
set -eu -o pipefail

if [ $# -lt 1 ] || [ $# -gt 2 ]; then
  echo "usage: $0 <version> [changelog]" >&2
  exit 2
fi
version="${1#v}"
changelog="${2:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/CHANGELOG.md}"

section="$(awk -v v="$version" '
  /^## \[/ {
    if (found) exit
    if (index($0, "## [" v "]") == 1) { found = 1; next }
  }
  found && !/^\[[^]]*\]: / { print }
' "$changelog")"
# Trim leading and trailing blank lines.
section="$(printf '%s\n' "$section" | sed -e '/./,$!d' | sed -e ':a' -e '/^\n*$/{$d;N;ba' -e '}')"

if [ -z "$section" ]; then
  echo "CHANGELOG.md has no notes under '## [${version}]'." >&2
  exit 1
fi
printf '%s\n' "$section"
