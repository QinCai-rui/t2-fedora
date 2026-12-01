#!/usr/bin/env bash
set -euo pipefail

upstream_repo=https://github.com/sharpenedblade/T2FanRD
fan_url="https://github.com/$FAN_REPO"
repo="$RUNNER_TEMP/fan-git"
git init --quiet "$repo"
cd "$repo"

fetch_candidate() {
  [[ $BASE =~ ^[0-9a-f]{40}$ && $UPSTREAM =~ ^[0-9a-f]{40}$ && $TREE =~ ^[0-9a-f]{40}$ ]]
  git fetch --no-tags --quiet "$fan_url.git" "$BASE"
  git fetch --no-tags --quiet "$upstream_repo.git" "$UPSTREAM"
  [[ $(git merge-tree --write-tree "$BASE" "$UPSTREAM") == "$TREE" ]]
}

case "$1" in
  plan)
    git fetch --no-tags --quiet "$fan_url.git" refs/heads/main:refs/heads/fan
    git fetch --no-tags --quiet "$upstream_repo.git" refs/heads/master:refs/heads/upstream
    base=$(git rev-parse refs/heads/fan)
    upstream=$(git rev-parse refs/heads/upstream)
    if git merge-base --is-ancestor "$upstream" "$base"; then
      echo 'T2FanRD already contains upstream master.'
      exit 0
    fi

    review="$RUNNER_TEMP/fan-review"
    mkdir "$review"
    if git merge-tree --write-tree "$base" "$upstream" > "$review/merge.txt"; then
      tree=$(<"$review/merge.txt")
      if [[ $tree == "$(git rev-parse "$base^{tree}")" ]]; then
        echo 'The upstream changes are already present.'
        exit 0
      fi
      git diff --no-ext-diff --no-textconv -U12 "$base" "$tree" > "$review/changes.diff"
      if git diff --quiet "$base" "$tree" -- . ':!src' ':!Cargo.toml' ':!Cargo.lock'; then
        reason=clean
        printf 'tree=%s\n' "$tree" >> "$GITHUB_OUTPUT"
      else
        reason='The merge changes files outside the Rust source and Cargo manifests.'
      fi
    else
      reason='The upstream changes conflict with the fork.'
      git diff --no-ext-diff --no-textconv -U12 "$base...$upstream" > "$review/changes.diff"
    fi
    printf '%s\n' "$reason" > "$review/status.txt"
    printf 'base=%s\nupstream=%s\nreason=%s\n' "$base" "$upstream" "$reason" >> "$GITHUB_OUTPUT"
    ;;
  test)
    fetch_candidate
    mkdir "$RUNNER_TEMP/fan-src"
    git archive "$TREE" | tar -x -C "$RUNNER_TEMP/fan-src"
    cd "$RUNNER_TEMP/fan-src"
    results="$RUNNER_TEMP/fan-tests.log"
    cargo test --release --locked | tee "$results"
    # A manifest or source change can make Cargo pass without running these tests.
    for test in \
      cpu_spinup::tests::one_second_at_100_does_not_move_a_steady_median \
      cpu_spinup::tests::median_follows_the_majority_of_the_window_in_both_directions \
      cpu_spinup::tests::sustained_100_moves_the_median_normally \
      fan_controller::tests::fan_ramps_from_current_rpm_and_releases_full_speed_gradually
    do
      if ! grep -Fxq "test $test ... ok" "$results"; then
        echo "::error::The release tests did not pass $test"
        exit 1
      fi
    done
    ;;
  publish)
    fetch_candidate
    latest=$(git ls-remote --exit-code "$fan_url.git" refs/heads/main | cut -f1)
    if [[ $latest != "$BASE" ]]; then
      echo 'T2FanRD main has advanced. The next run will review the new merge.'
      exit 0
    fi
    branch="sync/upstream-${UPSTREAM:0:12}-${BASE:0:12}"
    existing=$(gh api "repos/$FAN_REPO/pulls?state=all&head=${FAN_REPO%%/*}:$branch" --jq '.[0].html_url // empty')
    if [[ -n $existing ]]; then
      echo "Upstream revision already has a pull request: $existing"
      exit 0
    fi
    head=$(git ls-remote "$fan_url.git" "refs/heads/$branch" | cut -f1)
    if [[ -z $head ]]; then
      commit=$(git -c user.name='github-actions[bot]' \
        -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
        commit-tree "$TREE" -p "$BASE" -p "$UPSTREAM" -m "Merge upstream T2FanRD ${UPSTREAM:0:12}")
      git -c credential.helper= -c 'credential.helper=!gh auth git-credential' push \
        --force-with-lease="refs/heads/$branch:" "$fan_url.git" "$commit:refs/heads/$branch"
    else
      # Reuse a branch if a previous attempt pushed it before PR creation failed.
      git fetch --no-tags --quiet "$fan_url.git" "$head"
      [[ $(git show -s --format='%T %P' "$head") == "$TREE $BASE $UPSTREAM" ]]
    fi
    gh pr create --repo "$FAN_REPO" --base main --head "$branch" \
      --title "Sync upstream T2FanRD ${UPSTREAM:0:12}" --body-file - <<EOF
Merge [$UPSTREAM]($upstream_repo/commit/$UPSTREAM) into the fork. The release tests passed and OpenCode found no blockers in the merge. This has not been tested on hardware.

[Review and test run]($RUN_URL)

Use a merge commit to retain the upstream history.

---
<sub>*Posted on behalf of celery by $MODEL in OpenCode*</sub>
EOF
    ;;
  report)
    title="Review upstream T2FanRD ${UPSTREAM:0:12}"
    titles=$(gh api --paginate "repos/$GITHUB_REPOSITORY/issues?state=all&per_page=100" \
      --jq '.[] | select(.pull_request | not) | .title')
    if grep -Fxq "$title" <<< "$titles"; then
      exit 0
    fi
    gh issue create --repo "$GITHUB_REPOSITORY" --title "$title" --body-file - <<EOF
Upstream published [$UPSTREAM]($upstream_repo/commit/$UPSTREAM). The workflow could not open a tested update for [$FAN_REPO]($fan_url).

$REASON

[Review and test run]($RUN_URL)

---
<sub>*Posted on behalf of celery by $MODEL in OpenCode*</sub>
EOF
    ;;
esac
