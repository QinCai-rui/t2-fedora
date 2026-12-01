#!/usr/bin/env bash
set -euo pipefail

patches=kernel/linux-t2-patches
upstream_repo=https://github.com/t2linux/linux-t2-patches

if [[ $1 == report ]]; then
  title="Review upstream T2 patches (${UPSTREAM:0:12})"
  detail='The update changes files outside the supported patch data or changes a version file to an unsupported format.'
  if [[ $REPORT == push ]]; then
    detail='GitHub did not accept the review branch. See the publishing step for details.'
  fi
  titles=$(gh api --paginate "repos/$GITHUB_REPOSITORY/issues?state=all&per_page=100" \
    --jq '.[] | select(.pull_request | not) | .title')
  if ! grep -Fxq "$title" <<< "$titles"; then
    gh issue create --repo "$GITHUB_REPOSITORY" --title "$title" --body-file - <<EOF
The patch sync workflow did not publish [upstream revision \`$UPSTREAM\`]($upstream_repo/commit/$UPSTREAM) to [$PATCH_REPO]($GITHUB_SERVER_URL/$PATCH_REPO).

$detail

[Review the workflow run]($GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID).

---
<sub>*Posted on behalf of celery by ${MODEL:-gpt-6.2-sol} in OpenCode*</sub>
EOF
  fi
  exit 0
fi

patch_data_only() {
  local before=$1 after=$2 path entry version apfs_version
  git -C "$patches" diff --name-only --no-renames -z "$before" "$after" \
    > "$RUNNER_TEMP/patch-sync-paths" || return 1
  while IFS= read -r -d '' path; do
    [[ $path != */* ]] || return 1
    case "$path" in
      *.patch|apfs_ver|extra_config|version|README.md) ;;
      *) return 1 ;;
    esac
    entry=$(git -C "$patches" ls-tree "$after" -- ":(literal)$path") || return 1
    [[ -z $entry || $entry == '100644 blob '* ]] || return 1
  done < "$RUNNER_TEMP/patch-sync-paths"
  version=$(git -C "$patches" show "$after:version") || return 1
  [[ $version =~ ^KVER=[0-9]+\.[0-9]+(\.[0-9]+|-rc[0-9]+)?$ ]] || return 1
  apfs_version=$(git -C "$patches" show "$after:apfs_ver") || return 1
  [[ $apfs_version =~ ^CURRENT_HASH=[0-9a-f]{40}$'\n'RELEASE_VER=[0-9][0-9.-]*$ ]]
}

require_patch_token() {
  if [[ -z ${GH_TOKEN:-} ]]; then
    echo '::error::The patch sync workflow has no write credentials.'
    exit 1
  fi
}

git -C "$patches" config user.name 'github-actions[bot]'
git -C "$patches" config user.email '41898282+github-actions[bot]@users.noreply.github.com'
git -C "$patches" fetch --no-tags "$upstream_repo.git" \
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
  [[ -n $tree ]] && patch_data_only "$BASE" "$tree" || exit 0
  echo 'patch_data_only=true' >> "$GITHUB_OUTPUT"
  git -C "$patches" diff --cached --stat > .patch-sync-summary.txt
  git -C "$patches" log --format='%h %s' "$BASE..$UPSTREAM" >> .patch-sync-summary.txt
  exit 0
fi

if [[ $APPROVED == true && -n $tree && $tree == "$TESTED_TREE" ]] && patch_data_only "$BASE" "$tree"; then
  require_patch_token
  git -C "$patches" commit -m "merge: sync T2 patches from upstream"
  gh auth setup-git
  git -C "$patches" push origin HEAD:refs/heads/main
  exit 0
fi

common=$(git -C "$patches" merge-base "$BASE" "$UPSTREAM")
if ! patch_data_only "$common" "$UPSTREAM"; then
  echo 'report=patch-data' >> "$GITHUB_OUTPUT"
  exit 0
fi

require_patch_token
# Keep the actual conflicts visible in GitHub. The snapshot uses the upstream
# tree without copying any files from downstream main.
review_tree=$(git -C "$patches" rev-parse "$UPSTREAM^{tree}")
branch="sync/upstream-$UPSTREAM"
existing=$(gh api -X GET "repos/$PATCH_REPO/pulls" \
  -f "head=${PATCH_REPO%%/*}:$branch" -f base=main -f state=all --jq '.[0].html_url // empty')
if [[ -n $existing ]]; then
  echo "Upstream revision already has a pull request: $existing"
  exit 0
fi

head=$(git -C "$patches" ls-remote origin "refs/heads/$branch" | cut -f1)
if [[ -z $head ]]; then
  commit=$(git -C "$patches" commit-tree "$review_tree" -p "$UPSTREAM" \
    -m "Review upstream T2 patches ${UPSTREAM:0:12} [skip ci]")
  gh auth setup-git
  if ! git -C "$patches" push --force-with-lease="refs/heads/$branch:" origin "$commit:refs/heads/$branch"; then
    echo 'report=push' >> "$GITHUB_OUTPUT"
    exit 0
  fi
else
  git -C "$patches" fetch --no-tags origin "$head"
  [[ $(git -C "$patches" show -s --format='%T %P %s' "$head") \
    == "$review_tree $UPSTREAM Review upstream T2 patches ${UPSTREAM:0:12} [skip ci]" ]]
fi

{
  printf 'Sync upstream T2 patches at [`%s`](%s/commit/%s).\n\n' \
    "${UPSTREAM:0:12}" "$upstream_repo" "$UPSTREAM"
  printf 'The patch sync workflow could not approve this update. [Review the workflow results](%s/%s/actions/runs/%s).\n' \
    "$GITHUB_SERVER_URL" "$GITHUB_REPOSITORY" "$GITHUB_RUN_ID"
  printf '\nUse a merge commit to keep the upstream history. GitHub skips automatic CI on the initial review commit. If you resolve conflicts or push a fix, the usual checks can run on your changes.\n'
  printf '\n---\n<sub>*Posted on behalf of celery by %s in OpenCode*</sub>\n' "${MODEL:-gpt-6.2-sol}"
} > "$RUNNER_TEMP/patch-sync-pr.md"
gh api "repos/$PATCH_REPO/pulls" -f "head=$branch" -f base=main \
  -f title="Sync upstream T2 patches (${UPSTREAM:0:12})" -F body=@"$RUNNER_TEMP/patch-sync-pr.md" \
  --jq .html_url
