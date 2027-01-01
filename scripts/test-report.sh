#!/usr/bin/env bash
#
# Turn the output of scripts/integration-test.sh into the report attached to a
# GitHub Release, and a summary for its notes.
#
# Usage: test-report.sh <test-output.txt>
#   VERSION and IMAGE, when set, go into the header.
# Writes test-report.md and test-summary.md. Fails if the output does not end in
# a complete, passed run: an empty report would ship in silence.

set -euo pipefail

input=${1:?usage: test-report.sh <test-output.txt>}
if ! grep -qx 'All tests passed.' "$input" || grep -q '^FAIL ' "$input"; then
  echo "::error::$input is not the output of a passed test run" >&2
  exit 1
fi
count=$(grep -c '^ok   ' "$input")

{
  echo "# Test report${VERSION:+ — v$VERSION}"
  echo
  if [ -n "${IMAGE:-}" ]; then
    echo "Image: \`$IMAGE\` on $(uname -m)"
    echo
  fi
  echo "**$count checks passed**, run by \`scripts/integration-test.sh\` against the published image."
  sed -nE 's/^== (.*)$/\n## \1\n/p; s/^ok   (.*)$/- \1/p' "$input"
} > test-report.md

{
  echo
  echo "## Test results"
  echo
  echo "$count integration checks passed against the published image. The list is attached as \`test-report.md\`."
} > test-summary.md
echo "report: $count checks"
