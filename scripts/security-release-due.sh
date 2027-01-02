#!/usr/bin/env bash
#
# Does `dev` fix a known vulnerability that the published release still has?
#
# Called by security-release.yml. If so, the patch release starts now instead
# of on Friday; scripts/auto-release-check.sh still decides whether `dev` may be
# released at all.
#
# A finding is a fixable critical or high one of Trivy. Both sides are judged by
# the suppressions of `dev`: what is accepted there is no reason to hurry. Only
# the number is printed, never which vulnerability is meant.
#
# Usage: scripts/security-release-due.sh <latest.json> <dev.json>
#   Trivy's reports of `:latest` and `:dev`, both with dev's .trivyignore.yaml.
#   Writes due=true or due=false to $GITHUB_OUTPUT. Needs jq.

set -euo pipefail
export LC_ALL=C

latest=${1:?usage: security-release-due.sh <latest.json> <dev.json>}
dev=${2:?usage: security-release-due.sh <latest.json> <dev.json>}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# One line per finding: identifier and package. An image in which Trivy recognised
# no operating system was not looked at, and that is not "clean".
findings() {
  if ! jq -e 'has("SchemaVersion") and (.Metadata.OS.Family // "") != ""' "$1" > /dev/null 2>&1; then
    echo "::error::$1 is not a Trivy report of an image with a known operating system" >&2
    return 1
  fi
  jq -r '.Results[]?.Vulnerabilities[]? | [.VulnerabilityID, .PkgName] | @tsv' "$1" | sort -u
}

findings "$latest" > "$work/latest"
findings "$dev" > "$work/dev"
fixed=$(comm -23 "$work/latest" "$work/dev" | wc -l)
if [ "$fixed" -gt 0 ]; then due=true; else due=false; fi
echo "Findings in the release that dev no longer has: $fixed"
echo "due=$due" >> "${GITHUB_OUTPUT:-/dev/stdout}"
