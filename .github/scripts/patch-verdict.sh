#!/usr/bin/env bash
set -euo pipefail

work=patch-resolution
verdict=review
if [[ $REVIEW == success && -s $work/review.txt ]]; then
  verdict=$(head -n 1 "$work/review.txt")
fi

status='Needs review'
reason='OpenCode did not approve the patch update.'
case "$PLAN:$PREP:$verdict" in
  unsupported:*) reason='The update changes files outside the supported patch data or has an invalid version file.' ;;
  unresolved:*) reason='OpenCode could not produce a checked resolution. The upstream snapshot may still conflict.' ;;
  *:failure:*) reason='Fedora kernel prep failed. See the workflow log for the failing command.' ;;
  *:success:failed) reason='OpenCode found a problem that should block this update.' ;;
  *:success:safe)
    status='Approved'
    reason='Fedora kernel prep passed and OpenCode found no blockers.'
    echo 'approved=true' >> "$GITHUB_OUTPUT"
    ;;
esac

{
  printf '**Verdict: %s.** %s\n\n' "$status" "$reason"
  case "$PREP" in
    success) printf "Fedora kernel prep passed for \`%s\`.\n\n" "$(cat "$work/kernel-version.txt")" ;;
    failure) printf 'Fedora kernel prep did not pass.\n\n' ;;
    *) printf 'Fedora kernel prep did not run.\n\n' ;;
  esac
  if [[ -s $work/conflicted-files.txt ]]; then
    printf 'Conflicted patches:\n\n'
    while IFS= read -r file; do
      printf -- "- \`%s\`\n" "$file"
    done < "$work/conflicted-files.txt"
    printf '\n'
  fi
  if [[ -s $work/resolution.txt ]]; then
    printf 'OpenCode conflict resolution:\n\n'
    tail -n +2 "$work/resolution.txt" | head -c 6000 | sed 's/^/    /' || true
    printf '\n\n'
  fi
  if [[ $REVIEW == success && -s $work/review.txt ]]; then
    printf 'OpenCode review:\n\n'
    tail -n +2 "$work/review.txt" | head -c 6000 | sed 's/^/    /' || true
    printf '\n\n'
  fi
  printf 'Kernel compilation and hardware were not tested.\n\n'
  printf '[Workflow run](%s/%s/actions/runs/%s)\n' "$GITHUB_SERVER_URL" "$GITHUB_REPOSITORY" "$GITHUB_RUN_ID"
} > "$work/verdict.md"

cat "$work/verdict.md" >> "$GITHUB_STEP_SUMMARY"
