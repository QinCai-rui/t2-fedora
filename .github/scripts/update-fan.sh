#!/usr/bin/env bash
set -euo pipefail

spec=t2fanrd/t2fanrd.spec
repo=$(awk '$1 == "%global" && $2 == "forgeurl" { print $3 }' "$spec")
current=$(awk '$1 == "%global" && $2 == "commit" { print $3 }' "$spec")
latest=$(git ls-remote --exit-code "$repo.git" refs/heads/main | cut -f1)
[[ $current =~ ^[0-9a-f]{40}$ && $latest =~ ^[0-9a-f]{40}$ ]]
if [[ $current == "$latest" ]]; then
  exit 0
fi

# Keep the same RPM name and give each source change a higher release.
release=$(sed -nE 's/^Release:[[:blank:]]+([0-9]+)%\{\?dist\}$/\1/p' "$spec")
if [[ ! $release =~ ^[1-9][0-9]*$ ]]; then
  echo "::error::Expected a numeric RPM release in $spec"
  exit 1
fi
sed -i -E \
  -e "s/^(%global commit )$current$/\1$latest/" \
  -e "s/^(Release:[[:blank:]]+)$release(%\{\?dist\})$/\1$((release + 1))\2/" \
  "$spec"
