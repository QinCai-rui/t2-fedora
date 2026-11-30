#!/usr/bin/env bash
set -euo pipefail

latest=$(bash kernel/latest-fedora-version.sh)
current=$(cat kernel/version)
comparison=0
rpmdev-vercmp "$latest" "$current" || comparison=$?
case $comparison in
  0|12) latest=$current ;;
  11) ;;
  *) exit "$comparison" ;;
esac

patches=kernel/linux-t2-patches
git config --global --add safe.directory "$PWD/$patches"
git -C "$patches" fetch --no-tags origin '+refs/heads/main:refs/remotes/origin/main'
pin=$(git -C "$patches" rev-parse HEAD)
tip=$(git -C "$patches" rev-parse origin/main)
if ! git -C "$patches" merge-base --is-ancestor "$pin" "$tip"; then
  printf 'Pinned T2 patches are outside the patch fork main history: %s\n' "$pin" >&2
  exit 1
fi

find_compatible_pin() {
  local version=$1 candidates candidate minimum series status
  series=${version%.*-*}
  candidates=$(git -C "$patches" rev-list --first-parent "$pin..$tip")
  for candidate in $candidates "$pin"; do
    minimum=$(git -C "$patches" show "$candidate:version")
    [[ $minimum == KVER=* ]] || return 2
    minimum=${minimum#KVER=}
    case $minimum in
      "$series"|"$series".*|"$series"-rc*) ;;
      *) continue ;;
    esac
    status=0
    rpmdev-vercmp "${minimum/-rc/~rc}" "${version%%-*}" >&2 || status=$?
    case $status in
      0|12) printf '%s\n' "$candidate"; return ;;
      11) ;;
      *) return 2 ;;
    esac
  done
  return 1
}

status=0
selected=$(find_compatible_pin "$latest") || status=$?
if [[ $status == 1 && $latest != "$current" ]]; then
  printf 'Waiting for T2 patches for Fedora kernel %s.\n' "$latest"
  latest=$current
  selected=$(find_compatible_pin "$latest")
elif [[ $status != 0 ]]; then
  printf 'Could not select T2 patches for Fedora kernel %s.\n' "$latest" >&2
  exit 1
fi

printf '%s\n' "$latest" > kernel/version
if [[ $selected != "$pin" ]]; then
  git -C "$patches" checkout --detach "$selected"
fi
