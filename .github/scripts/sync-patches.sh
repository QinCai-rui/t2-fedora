#!/usr/bin/env bash
set -euo pipefail

patches=kernel/linux-t2-patches
upstream_repo=https://github.com/t2linux/linux-t2-patches
work=patch-resolution
attribution="<sub>*Posted on behalf of celery by ${MODEL:-gpt-6.2-sol} in OpenCode*</sub>"
mkdir -p "$work"

patch_data_only() {
  local before=$1 after=$2 path entry version apfs_version
  local apfs_format=$'^CURRENT_HASH=[0-9a-f]{40}\nRELEASE_VER=[0-9][0-9.-]*$'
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
  [[ $apfs_version =~ $apfs_format ]]
}

require_patch_token() {
  if [[ -z ${GH_TOKEN:-} ]]; then
    echo '::error::The patch sync workflow has no write credentials.'
    exit 1
  fi
}

if [[ $1 != report ]]; then
  git -C "$patches" config user.name 'github-actions[bot]'
  git -C "$patches" config user.email '41898282+github-actions[bot]@users.noreply.github.com'
  git -C "$patches" fetch --no-tags "$upstream_repo.git" \
    '+refs/heads/main:refs/remotes/upstream/main'
fi

case "$1" in
  plan)
    BASE=$(git -C "$patches" rev-parse HEAD)
    UPSTREAM=$(git -C "$patches" rev-parse upstream/main)
    if git -C "$patches" merge-base --is-ancestor "$UPSTREAM" "$BASE"; then
      echo 'The patch fork already includes upstream main.'
      exit 0
    fi
    printf 'base=%s\nupstream=%s\n' "$BASE" "$UPSTREAM" >> "$GITHUB_OUTPUT"

    if ! common=$(git -C "$patches" merge-base "$BASE" "$UPSTREAM") ||
        ! patch_data_only "$common" "$UPSTREAM"; then
      echo 'plan=unsupported' >> "$GITHUB_OUTPUT"
      exit 0
    fi

    if ! git -C "$patches" -c merge.conflictStyle=diff3 merge --no-commit --no-ff "$UPSTREAM" &&
        ! bash .github/scripts/resolve-patch-conflicts.sh; then
      echo 'plan=unresolved' >> "$GITHUB_OUTPUT"
      exit 0
    fi
    tree=$(git -C "$patches" write-tree)
    if ! patch_data_only "$BASE" "$tree"; then
      echo 'plan=unsupported' >> "$GITHUB_OUTPUT"
      exit 0
    fi

    git -C "$patches" diff --binary --full-index --no-renames --no-ext-diff --no-textconv \
      "$BASE" "$tree" > "$work/candidate.diff"
    printf 'tree=%s\nplan=candidate\n' "$tree" >> "$GITHUB_OUTPUT"
    ;;

  publish)
    [[ $BASE =~ ^[0-9a-f]{40}$ && $UPSTREAM =~ ^[0-9a-f]{40}$ ]]
    if [[ $(git -C "$patches" rev-parse HEAD) != "$BASE" ]] ||
        ! git -C "$patches" merge-base --is-ancestor "$UPSTREAM" upstream/main; then
      echo 'A branch moved while the proposal was being checked. The next sync will check again.'
      exit 0
    fi

    if [[ $PLAN == unsupported ]] ||
        ! common=$(git -C "$patches" merge-base "$BASE" "$UPSTREAM") ||
        ! patch_data_only "$common" "$UPSTREAM"; then
      echo 'report=patch-data' >> "$GITHUB_OUTPUT"
      exit 0
    fi

    tree=
    if [[ $PLAN == candidate ]]; then
      [[ $TESTED_TREE =~ ^[0-9a-f]{40}$ && -f $work/candidate.diff ]]
      if [[ -s $work/candidate.diff ]]; then
        git -C "$patches" apply --cached --whitespace=nowarn "$PWD/$work/candidate.diff"
      fi
      tree=$(git -C "$patches" write-tree)
      if [[ $tree != "$TESTED_TREE" ]] || ! patch_data_only "$BASE" "$tree"; then
        echo '::error::The artifact does not reproduce the checked patch tree.'
        exit 1
      fi
    else
      [[ $PLAN == unresolved ]]
    fi

    require_patch_token
    branch="sync/upstream-$UPSTREAM"
    ref="refs/heads/$branch"
    pulls=$(gh api -X GET "repos/$PATCH_REPO/pulls" \
      -f "head=${PATCH_REPO%%/*}:$branch" -f base=main -f state=all)
    existing=$(jq -r '[.[] | select(.state == "open")][0].number // empty' <<< "$pulls")

    snapshot_tree=$(git -C "$patches" rev-parse "$UPSTREAM^{tree}")
    snapshot_subject="Review upstream T2 patches ${UPSTREAM:0:12} [skip ci]"
    candidate_subject="Review prepared T2 patches ${UPSTREAM:0:12} [skip ci]"
    head=$(git -C "$patches" ls-remote origin "$ref" | cut -f1)
    head_info=
    if [[ -n $head ]]; then
      git -C "$patches" fetch --no-tags origin "$ref"
      head_info=$(git -C "$patches" show -s --format='%T %P %s' "$head")
    fi

    prior=other
    if [[ $head_info == "$snapshot_tree $UPSTREAM $snapshot_subject" ]]; then
      prior=snapshot
    elif [[ -n $tree && $head_info == "$tree $BASE "*"$candidate_subject" ]] &&
        git -C "$patches" merge-base --is-ancestor "$UPSTREAM" "$head"; then
      prior=candidate
    fi

    parent=$UPSTREAM
    if [[ $prior != other ]]; then
      # Include the existing sync branch in the merge without rewriting its history.
      parent=$head
    fi

    publish_note=
    if [[ $APPROVED == true && -n $tree ]]; then
      commit=$(git -C "$patches" commit-tree "$tree" -p "$BASE" -p "$parent" \
        -m 'merge: sync T2 patches from upstream')
      gh auth setup-git
      if git -C "$patches" push origin "$commit:refs/heads/main"; then
        if [[ -n $existing ]]; then
          {
            printf "Synced the checked merge to \`main\` as [\`%s\`](%s/%s/commit/%s).\n\n" \
              "${commit:0:12}" "$GITHUB_SERVER_URL" "$PATCH_REPO" "$commit"
            cat "$work/verdict.md"
            printf '\n---\n%s\n' "$attribution"
          } > "$work/pr.md"
          gh pr comment "$existing" --repo "$PATCH_REPO" --body-file "$work/pr.md"
        fi
        exit 0
      fi
      publish_note="GitHub rejected the push to \`main\`. Use the review branch to merge this update."
    fi

    if [[ -z $existing && $(jq 'length' <<< "$pulls") != 0 ]]; then
      echo "The pull request for this revision is already closed. $publish_note"
      exit 0
    fi

    review_tree=$snapshot_tree
    parents=(-p "$UPSTREAM")
    scope='This branch contains the upstream snapshot and may still conflict.'
    commit=$head

    if [[ -n $tree ]]; then
      review_tree=$tree
      parents=(-p "$BASE" -p "$parent")
      scope='This branch contains the prepared merge. Use a merge commit to keep the upstream history.'
      if [[ $prior == snapshot ]]; then
        commit=
      fi
    fi
    if [[ -n $commit && $prior == other ]]; then
      scope='The review branch already has a different head. This verdict covers the latest sync attempt.'
    fi

    if [[ -z $commit ]]; then
      subject=$snapshot_subject
      if [[ -n $tree ]]; then
        subject=$candidate_subject
      fi
      commit=$(git -C "$patches" commit-tree "$review_tree" "${parents[@]}" -m "$subject")
      gh auth setup-git
      if ! git -C "$patches" push origin "$commit:$ref"; then
        if [[ -z $existing ]]; then
          echo 'report=push' >> "$GITHUB_OUTPUT"
          exit 0
        fi
        scope='GitHub rejected the update to this branch. This verdict covers the sync attempt.'
      fi
    fi

    {
      printf "Upstream revision [\`%s\`](%s/commit/%s).\n\n" "${UPSTREAM:0:12}" "$upstream_repo" "$UPSTREAM"
      cat "$work/verdict.md"
      if [[ -n $publish_note ]]; then
        printf '\n%s\n' "$publish_note"
      fi
      printf '\n%s\n' "$scope"
      printf '\n---\n%s\n' "$attribution"
    } > "$work/pr.md"

    if [[ -z $existing ]]; then
      existing=$(gh api "repos/$PATCH_REPO/pulls" \
        -f "head=$branch" -f base=main \
        -f title="Sync upstream T2 patches (${UPSTREAM:0:12})" \
        -F body=@"$work/pr.md" --jq .number)
    else
      gh pr comment "$existing" --repo "$PATCH_REPO" --body-file "$work/pr.md"
    fi
    echo "pull_request=$existing" >> "$GITHUB_OUTPUT"
    ;;

  report)
    title="Review upstream T2 patches (${UPSTREAM:0:12})"
    titles=$(gh api --paginate "repos/$GITHUB_REPOSITORY/issues?state=all&per_page=100" \
      --jq '.[] | select(.pull_request | not) | .title')
    if ! grep -Fxq "$title" <<< "$titles"; then
      gh issue create --repo "$GITHUB_REPOSITORY" --title "$title" --body-file - <<EOF
The patch sync workflow did not publish [upstream revision \`$UPSTREAM\`]($upstream_repo/commit/$UPSTREAM) to [$PATCH_REPO]($GITHUB_SERVER_URL/$PATCH_REPO).

$DETAIL

$(cat "$work/verdict.md")

---
$attribution
EOF
    fi
    ;;
esac
