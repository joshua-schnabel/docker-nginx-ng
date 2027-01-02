#!/usr/bin/env bash
#
# Decide whether `dev` gets an automatic release, and write its
# changelog entry if it does.
#
# Updates that reach `dev` reach nobody until a release ships them, and until
# 2026-12 every release needed the maintainer. release-dispatch.yml's weekly
# schedule calls this; a release happens only when all of these hold:
#
#   1. Since the newest `v*` tag, `apk-packages.lock` or the `Dockerfile`
#      changed — something users would actually receive.
#   2. Nothing else that ships changed. An allowlist, not a denylist: besides
#      the lock, only files that never reach the image or its behaviour — the
#      changelog, docs, Markdown, `.github/`, `.claude/`, `scripts/`, the
#      integration test's compose file — and in the Dockerfile only the digest
#      of the same base image tag. `application/`, `nginx/`,
#      `apk-packages.txt`, `.trivyignore.yaml`, another Alpine branch or a
#      Dockerfile instruction wait for a release the maintainer starts.
#      Renames count as a deletion plus an addition, so a file moved out of a
#      held path still holds the release.
#   3. No release is already in flight: no open PR from `release/*` into
#      `main`, and `main` is the newest tag's commit.
#   4. The newest push or dispatch run of `ci.yml` and of `security.yml` on
#      `dev` succeeded, for `dev`'s current head commit.
#
# If they hold, a "Dependencies updated" entry listing what moved is added
# under `## [Unreleased]` / `### Changed` in CHANGELOG.md, and `due=true` is
# written to $GITHUB_OUTPUT. Otherwise the reason is printed and `due=false`.
# Not releasing is the normal outcome, not an error. If 2. is the reason,
# `held=true` is written as well: security-release.yml reports that.
#
# Usage: scripts/auto-release-check.sh
#   Run in a checkout of `dev` with tags and history (fetch-depth 0).
#   Needs git, gh (GH_TOKEN, GH_REPO, with actions: read) and jq.

set -euo pipefail
# `sort` and `join` must agree on the order, whatever the runner's locale.
export LC_ALL=C

out=${GITHUB_OUTPUT:-/dev/stdout}
skip() { echo "No automatic release: $*"; echo "due=false" >> "$out"; exit 0; }
# As opposed to a skip that resolves itself: only the maintainer can go on.
hold() { echo "held=true" >> "$out"; skip "$@"; }

# Use the same ordering as the release gate, including prerelease precedence.
tags=$(git tag -l 'v*')
version=$(python3 scripts/release-version.py <<< "$tags")
last=${version:+v$version}
[ -n "$last" ] || skip "no release tag to compare with"
echo "Comparing dev with $last."

changed=$(git diff --no-renames --name-only "$last" HEAD)
grep -qxE 'apk-packages\.lock|Dockerfile' <<< "$changed" \
  || skip "no dependency changed since $last"
held=$(grep -vxE 'apk-packages\.lock|Dockerfile|docker-compose\.integration\.yml|[^/]*\.md|docs/.*|\.github/.*|\.claude/.*|scripts/.*' \
         <<< "$changed" || true)
if [ -n "$held" ]; then
  hold "these wait for the maintainer: $(tr '\n' ' ' <<< "$held")"
fi
# In the Dockerfile, only the base image's digest may move. Headers are `--- a/`
# and `+++ b/`; every other changed line has to be a FROM line.
dockerfile_other=$(git diff --no-renames "$last" HEAD -- Dockerfile \
                     | grep -E '^[-+]' | grep -vE '^(\+\+\+ b/|--- a/)' | grep -cvE '^[-+]FROM ' || true)
[ "$dockerfile_other" = 0 ] \
  || hold "the Dockerfile changed beyond its FROM lines since $last"
# Another Alpine branch brings another nginx. That is no patch release.
base() { git show "$1:Dockerfile" | sed -n 's/^FROM \([^@ ]*\).*/\1/p'; }
[ "$(base "$last")" = "$(base HEAD)" ] \
  || hold "the base image moved to another tag since $last"

# A release already under way is not started twice: the same version would
# be computed again, and its branch and PR already exist. Not from a fork, whose
# branch anybody can name `release/…`.
open_release=$(gh pr list --base main --state open --json headRefName,isCrossRepository \
                 --jq '[.[] | select((.isCrossRepository | not) and (.headRefName | startswith("release/")))] | length')
[ "$open_release" = 0 ] || skip "a release PR into main is still open"
git fetch -q --no-tags origin main
[ "$(git rev-parse FETCH_HEAD)" = "$(git rev-list -n1 "$last")" ] \
  || skip "main has moved past $last without a tag; a release is under way or its tag failed"

head_sha=$(git rev-parse HEAD)
for workflow in ci.yml security.yml; do
  run=$(gh run list --workflow "$workflow" --branch dev --limit 20 \
          --json headSha,status,conclusion,event \
        | jq -r --arg sha "$head_sha" \
            'map(select(.event == "push" or .event == "workflow_dispatch"))[0] // {}
             | "\(.headSha) \(.status) \(.conclusion)"')
  [ "$run" = "$head_sha completed success" ] \
    || skip "$workflow on dev is not green for $head_sha (newest run: $run)"
done

# ── What moved ──────────────────────────────────────────────────────────────
# Name and version, tab-separated; a package whose versions differ is listed
# old → new, one that appeared or left as new or removed.
pairs() {
  git show "$1:apk-packages.lock" 2>/dev/null | grep -v '^#' | tr '=' '\t' | sort -t $'\t' -k1,1
}
packages=$(join -t $'\t' -a1 -a2 -e '-' -o 0,1.2,2.2 <(pairs "$last") <(pairs HEAD) \
         | awk -F'\t' '$2 != $3 {
                  if ($2 == "-") printf "%s %s (new), ", $1, $3
                  else if ($3 == "-") printf "%s (removed), ", $1
                  else printf "%s %s → %s, ", $1, $2, $3 }' \
         | sed 's/, $//')
# The image is the first FROM argument that is not a flag (`--platform=…`).
images=$(git diff --no-renames "$last" HEAD -- Dockerfile \
           | grep -E '^\+FROM ' \
           | awk '{for (i = 2; i <= NF; i++) if ($i !~ /^--/) {r=$i; break}
                   sub(/@sha256:.*/, "", r); print r}' \
           | sort -u | paste -sd ',' | sed 's/,/, /g' || true)

entry="- **Dependencies updated.** An automatic patch release: since $last only packages or the base image moved on \`dev\`, and every gate passed."
[ -n "$packages" ] && entry+=" Packages: ${packages}."
[ -n "$images" ] && entry+=" Base image rebuilt: \`${images}\`."

# Into ## [Unreleased] / ### Changed, creating the subsection if it is
# missing. Substring comparison, not a regex: see PIT-27 of the pipeline standard on gawk.
awk -v entry="$entry" '
  function flush() { if (!done) { print "### Changed"; print ""; print entry; print ""; done = 1 } }
  $0 == "## [Unreleased]"          { inrel = 1; print; next }
  inrel && $0 == "### Changed"     { print; getline; print; print entry; done = 1; next }
  inrel && (substr($0,1,4) == "## [" || $0 == "### Fixed" || $0 == "### Security" \
            || $0 == "### Deprecated" || $0 == "### Removed") { flush(); inrel = 0 }
  { print }
  END { if (inrel) flush() }
' CHANGELOG.md > CHANGELOG.new
mv CHANGELOG.new CHANGELOG.md
grep -qF -- "$entry" CHANGELOG.md || { echo "::error::the changelog entry was not written"; exit 1; }

echo "Due: $entry"
echo "due=true" >> "$out"
