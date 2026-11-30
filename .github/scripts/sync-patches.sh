#!/usr/bin/env bash
set -euo pipefail

patches=kernel/linux-t2-patches
git -C "$patches" config user.name 'github-actions[bot]'
git -C "$patches" config user.email '41898282+github-actions[bot]@users.noreply.github.com'
git -C "$patches" fetch --no-tags https://github.com/t2linux/linux-t2-patches.git \
  '+refs/heads/main:refs/remotes/upstream/main'

if [[ $1 == plan ]]; then
  BASE=$(git -C "$patches" rev-parse HEAD)
  UPSTREAM=$(git -C "$patches" rev-parse upstream/main)
  if git -C "$patches" merge-base --is-ancestor "$UPSTREAM" "$BASE"; then
    echo 'The patch fork already includes upstream main.'
    exit 0
  fi
  printf 'base=%s\nupstream=%s\n' "$BASE" "$UPSTREAM" >> "$GITHUB_OUTPUT"
else
  [[ $1 == publish && $BASE =~ ^[0-9a-f]{40}$ && $UPSTREAM =~ ^[0-9a-f]{40}$ ]]
  if [[ $(git -C "$patches" rev-parse HEAD) != "$BASE" ]] ||
      ! git -C "$patches" merge-base --is-ancestor "$UPSTREAM" upstream/main; then
    echo 'A branch moved while the proposal was being checked. The next sync will check again.'
    exit 0
  fi
fi

if git -C "$patches" merge --no-commit --no-ff "$UPSTREAM"; then
  tree=$(git -C "$patches" write-tree)
else
  git -C "$patches" merge --abort
  tree=
fi

if [[ $1 == plan ]]; then
  printf 'tree=%s\n' "$tree" >> "$GITHUB_OUTPUT"
  [[ -n $tree ]] || exit 0
  git -C "$patches" diff --cached --name-only --no-renames -z > "$RUNNER_TEMP/patch-sync-paths"
  while IFS= read -r -d '' path; do
    [[ $path != */* ]] || exit 0
    case "$path" in
      *.patch|apfs_ver|extra_config|version|README.md) ;;
      *) exit 0 ;;
    esac
    mode=$(git -C "$patches" ls-files --stage -- "$path" | cut -d ' ' -f1)
    [[ -z $mode || $mode == 100644 ]] || exit 0
  done < "$RUNNER_TEMP/patch-sync-paths"
  version=$(cat "$patches/version")
  [[ $version =~ ^KVER=[0-9]+\.[0-9]+(\.[0-9]+|-rc[0-9]+)?$ ]] || exit 0
  apfs_version=$(cat "$patches/apfs_ver")
  [[ $apfs_version =~ ^CURRENT_HASH=[0-9a-f]{40}$'\n'RELEASE_VER=[0-9][0-9.-]*$ ]] || exit 0
  echo 'patch_data_only=true' >> "$GITHUB_OUTPUT"
  git -C "$patches" diff --cached --stat > .patch-sync-summary.txt
  git -C "$patches" log --format='%h %s' "$BASE..$UPSTREAM" >> .patch-sync-summary.txt
  exit 0
fi

[[ -n ${GH_TOKEN:-} ]] || {
  echo '::error::The patch sync workflow has no write credentials.'
  exit 1
}
if [[ $APPROVED == true && -n $tree && $tree == "$TESTED_TREE" ]]; then
  git -C "$patches" commit -m "merge: sync T2 patches from upstream"
  gh auth setup-git
  git -C "$patches" push origin HEAD:refs/heads/main
  exit 0
fi

# Keep unreviewed upstream changes on the upstream fork so fork PR restrictions apply.
if [[ -n $(gh api -X GET "repos/$PATCH_REPO/pulls" -f head=t2linux:main -f base=main \
  --jq '.[].number') ]]; then
  exit 0
fi
{
  printf 'Sync upstream T2 patches at [`%s`](https://github.com/t2linux/linux-t2-patches/commit/%s).\n\n' \
    "${UPSTREAM:0:12}" "$UPSTREAM"
  printf 'The patch sync workflow could not approve this update. [Review the workflow results](%s/%s/actions/runs/%s).\n' \
    "$GITHUB_SERVER_URL" "$GITHUB_REPOSITORY" "$GITHUB_RUN_ID"
} > "$RUNNER_TEMP/patch-sync-pr.md"
gh api "repos/$PATCH_REPO/pulls" -f head=t2linux:main -f base=main \
  -f title="Sync upstream T2 patches (${UPSTREAM:0:12})" -F body=@"$RUNNER_TEMP/patch-sync-pr.md" \
  --jq .html_url
