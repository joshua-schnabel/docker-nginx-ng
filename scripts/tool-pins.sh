#!/usr/bin/env bash
#
# Read and move the tool pins in .github/tool-pins.env.
#
#   tool-pins.sh get <NAME>   print one pin, after checking it against its
#                             pattern; fail if it is missing or malformed
#   tool-pins.sh update       look up the newest release of each tool and
#                             rewrite the file; print one line per pin moved
#
# Why a file and a script: Dependabot cannot see these pins (see the file's
# header), and the job that moves them uses the maintenance app, whose token
# deliberately lacks the Workflows permission — so the pins cannot sit in a
# workflow file. Every workflow that needs one reads it through `get`, which
# means a malformed value fails the job that uses it instead of reaching a
# `docker run`.
#
# `update` picks, per tool:
#   HADOLINT_IMAGE    the newest GitHub release that has been out for
#   ACTIONLINT_IMAGE  PIN_COOLDOWN_DAYS, and the Docker Hub digest of its tag
#   SEMGREP_IMAGE     the digest `semgrep/semgrep:latest` points to, and the
#                     version tag that has the same digest. Semgrep promotes a
#                     release to `latest` only after it has settled, which is
#                     its own cooldown.
# It only ever moves a pin forward. The answers of GitHub and
# Docker Hub are untrusted: a value that does not match a strict pattern
# counts as a failed lookup, and a failed lookup leaves the pin as it is,
# with a warning.
#
# Needs curl and jq; `update` also needs gh with a token (any token reads a
# public repository's releases).

set -euo pipefail

file=${TOOL_PINS_FILE:-$(cd "$(dirname "$0")/.." && pwd)/.github/tool-pins.env}
cooldown=${PIN_COOLDOWN_DAYS:-2}

semver='[0-9]+\.[0-9]+\.[0-9]+'
digest='sha256:[0-9a-f]{64}'
pattern() {
  case $1 in
    HADOLINT_IMAGE)   echo "^hadolint/hadolint:v${semver}@${digest}\$" ;;
    ACTIONLINT_IMAGE) echo "^rhysd/actionlint:${semver}@${digest}\$" ;;
    SEMGREP_IMAGE)    echo "^semgrep/semgrep:${semver}@${digest}\$" ;;
    *) echo "unknown pin: $1" >&2; return 1 ;;
  esac
}

get() {
  local re value
  re=$(pattern "$1")
  # Exactly one line may name the pin; a second would make the answer depend
  # on which one a reader happens to take.
  value=$(grep -E "^$1=" "$file" || true)
  if [ "$(grep -c . <<< "$value")" != 1 ]; then
    echo "::error::$1 must appear exactly once in $file" >&2
    return 1
  fi
  value=${value#*=}
  if ! [[ $value =~ $re ]]; then
    echo "::error::$1 in $file does not match $re" >&2
    return 1
  fi
  printf '%s\n' "$value"
}

[ "${1:-}" = get ] && { get "${2:?usage: tool-pins.sh get <NAME>}"; exit; }
[ "${1:-}" = update ] || { echo "usage: tool-pins.sh get <NAME> | update" >&2; exit 2; }

# ── update ─────────────────────────────────────────────────────────────────
since=$(date -u -d "@$(( $(date -u +%s) - cooldown * 86400 ))" +%Y-%m-%dT%H:%M:%SZ)
dated='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z$'
hub=https://hub.docker.com/v2/repositories
fetch() { curl -fsS --max-time 30 "$1"; }
warn() { echo "::warning::Could not look up the newest $1; its pin stays as it is." >&2; }
# True if version $1 is higher than version $2.
newer() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1)" = "$1" ]; }
# Newest "<version>\t<date>" line on stdin whose version is plain SemVer and
# whose date is before the cooldown. Empty if there is none.
settled() {
  awk -F'\t' -v s="$since" '$1 ~ /^[0-9]+\.[0-9]+\.[0-9]+$/ && $2 < s' \
    | sort -t "$(printf '\t')" -k1,1V | tail -n 1
}
set_pin() {
  local name=$1 old=$2 new=$3 re
  re=$(pattern "$name")
  [[ $new =~ $re ]] || { echo "::error::refusing to write $name=$new" >&2; return 1; }
  sed -i "s|^$name=.*\$|$name=$new|" "$file"
  echo "$name: ${old%@*} -> ${new%@*}"
}

# github_image <PIN> <image, also the GitHub repository> <prefix of its image tags>
github_image() {
  local pin=$1 image=$2 prefix=$3 old cur line new at sha
  old=$(get "$pin")
  cur=${old#*:}; cur=${cur%@*}; cur=${cur#"$prefix"}
  if line=$(gh api "repos/$image/releases?per_page=30" \
              --jq '.[] | select((.draft or .prerelease) | not) | "\(.tag_name)\t\(.published_at)"' \
              | sed 's/^v//' | settled) \
     && IFS=$'\t' read -r new at <<< "$line" && [[ $new =~ ^${semver}$ ]] && [[ $at =~ $dated ]]; then
    if newer "$new" "$cur"; then
      if sha=$(fetch "$hub/$image/tags/$prefix$new" | jq -r '.digest // empty') && [[ $sha =~ ^${digest}$ ]]; then
        set_pin "$pin" "$old" "$image:$prefix$new@$sha"
      else
        warn "$image digest"
      fi
    fi
  else
    warn "$image"
  fi
}
github_image HADOLINT_IMAGE hadolint/hadolint v
github_image ACTIONLINT_IMAGE rhysd/actionlint ""

# Semgrep
old=$(get SEMGREP_IMAGE)
if sha=$(fetch "$hub/semgrep/semgrep/tags/latest" | jq -r '.digest // empty') && [[ $sha =~ ^${digest}$ ]]; then
  if [ "$sha" != "${old#*@}" ]; then
    new=$(fetch "$hub/semgrep/semgrep/tags?page_size=50&ordering=last_updated" \
            | jq -r --arg d "$sha" '(.results // [])[] | select(.digest == $d) | .name' \
            | grep -E "^${semver}\$" | sort -V | tail -n 1 || true)
    cur=${old#*:}; cur=${cur%@*}
    if [[ $new =~ ^${semver}$ ]] && newer "$new" "$cur"; then
      set_pin SEMGREP_IMAGE "$old" "semgrep/semgrep:$new@$sha"
    else
      warn "Semgrep version behind latest"
    fi
  fi
else
  warn Semgrep
fi
