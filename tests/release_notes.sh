#!/usr/bin/env bash
# Exercise the same note extraction used by packaged and historical releases.
set -euo pipefail
cd "$(dirname "$0")/.."
fixture=$(mktemp)
trap 'rm -f "$fixture"' EXIT
printf '## [Unreleased]\nDraft\n## [2.0.0] - date\n \nFirst\n\nLast\n\t\n## [1.1.0]\n  \n## [1.0.0]\nOriginal\n\n[1.0.0]: url\n' > "$fixture"

check_notes() {
  local actual
  actual=$(release/release_notes.sh "$1" "$fixture")
  if [[ "$actual" != "$2" ]]; then
    printf 'Unexpected notes for %s: %q\n' "$1" "$actual" >&2
    exit 1
  fi
}
check_notes v2.0.0 $'First\n\nLast'
check_notes 1.0.0 Original
for version in 1.1.0 9.9.9; do
  if release/release_notes.sh "$version" "$fixture" 2>/dev/null; then
    echo "Accepted empty or missing notes for $version" >&2
    exit 1
  fi
done
