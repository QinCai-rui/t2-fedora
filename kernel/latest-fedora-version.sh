#!/usr/bin/env bash
set -euo pipefail

latest_srpm=$(dnf --repo=fedora --repo=updates repoquery --arch x86_64 \
  --latest-limit 1 --queryformat '%{sourcerpm}\n' kernel)
[[ $latest_srpm =~ ^kernel-([0-9]+\.[0-9]+\.[0-9]+-[0-9]+\.fc[0-9]+)\.src\.rpm$ ]] || {
  printf 'Unexpected Fedora kernel source RPM: %s\n' "$latest_srpm" >&2
  exit 1
}
printf '%s\n' "${BASH_REMATCH[1]}"
