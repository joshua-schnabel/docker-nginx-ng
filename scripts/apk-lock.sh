#!/usr/bin/env bash
#
# Keep apk-packages.lock: the exact version of every package in the image, those
# of the base image included.
#
#   apk-lock.sh update   resolve apk-packages.txt against Alpine's repositories
#                        and rewrite the lock; prints one line per change
#   apk-lock.sh check    offline: is the lock well-formed, and does it name
#                        every package of apk-packages.txt?
#
# Why a lock: nginx reaches the image through apk. Without it a new nginx changes
# no file in this repository, so no pull request shows it and no release follows.
#
# Alpine keeps only the newest build of a package in a stable branch. Once it
# replaces one, the image cannot be built from the old lock any more and the
# build fails until `update` has run. That is the price of knowing what is inside.
# .github/workflows/apk-lock.yml runs it every 12 hours.
#
# Nothing is installed by `update`: apk only simulates, for both architectures,
# inside the base image the Dockerfile names. Needs docker.

set -euo pipefail
cd "$(dirname "$0")/.."
export MSYS_NO_PATHCONV=1 LC_ALL=C

wanted=apk-packages.txt
lock=apk-packages.lock
name='[a-z0-9][a-zA-Z0-9._+-]*'
entry="^${name}=[0-9][a-zA-Z0-9._]*-r[0-9]+\$"

packages() { grep -vE '^(#|$)' "$1" || true; }

check() {
  local file=$1 bad=0 pkg names
  if [ -z "$(packages "$file")" ]; then echo "::error::$file is empty or missing"; return 1; fi
  if packages "$file" | grep -vE "$entry"; then
    echo "::error::$file: the lines above are not <name>=<version>-r<n>"; bad=1
  fi
  if [ -n "$(packages "$file" | cut -d= -f1 | sort | uniq -d)" ]; then
    echo "::error::$file names a package twice"; bad=1
  fi
  names=$(packages "$file" | cut -d= -f1)
  for pkg in $(packages "$wanted"); do
    grep -qxF -- "$pkg" <<< "$names" ||
      { echo "::error::$pkg is in $wanted but not in $file; run scripts/apk-lock.sh update"; bad=1; }
  done
  return "$bad"
}

update() {
  local base work arch
  if packages "$wanted" | grep -vE "^${name}\$"; then
    echo "::error::$wanted: the lines above are not package names"; return 1
  fi
  base=$(grep -m1 '^FROM ' Dockerfile | cut -d' ' -f2)
  [[ $base =~ ^alpine:[0-9.]+@sha256:[0-9a-f]{64}$ ]] || { echo "::error::unexpected base image: $base"; return 1; }
  work=$(mktemp -d)
  # shellcheck disable=SC2064  # expand now: $work is local
  trap "rm -rf '$work'" EXIT

  for arch in x86_64 aarch64; do
    # shellcheck disable=SC2016  # expanded inside the container
    packages "$wanted" | docker run --rm -i -e "ARCH=$arch" "$base" sh -euc '
      wanted=$(cat)
      root=/tmp/root
      mkdir -p $root/etc/apk/keys
      cp /usr/share/apk/keys/$ARCH/* $root/etc/apk/keys/
      cp /etc/apk/repositories $root/etc/apk/
      apk add --quiet --root $root --arch $ARCH --initdb
      apk add --root $root --arch $ARCH --no-cache --simulate $(apk info --quiet) $wanted
    ' > "$work/$arch.log"
    sed -nE 's/^\([ 0-9]+\/[0-9]+\) Installing ([^ ]+) \(([^ )]+)\)$/\1=\2/p' "$work/$arch.log" | sort > "$work/$arch"
  done
  # Alpine builds the architectures separately; for a short while one is ahead.
  if ! diff "$work/x86_64" "$work/aarch64"; then
    echo "::error::the architectures do not offer the same versions yet; try again later"
    return 1
  fi
  {
    echo "# Written by scripts/apk-lock.sh update. Do not edit."
    cat "$work/x86_64"
  } > "$work/lock"
  check "$work/lock"
  if [ -f "$lock" ]; then
    packages "$lock" | sort -t= -k1,1 > "$work/old"
    packages "$work/lock" | sort -t= -k1,1 > "$work/new"
    join -t= -a1 -a2 -e none -o 0,1.2,2.2 "$work/old" "$work/new" |
      awk -F= '$2 != $3 { print $1 ": " $2 " -> " $3 }'
  fi
  cat "$work/lock" > "$lock"
  echo "$lock: $(packages "$lock" | wc -l) packages"
}

case "${1:-}" in
  check) check "$lock" && echo "$lock is complete" ;;
  update) update ;;
  *) echo "usage: $0 update | check" >&2; exit 2 ;;
esac
