#!/usr/bin/env bash
set -euo pipefail

work=patch-resolution

read_report() {
  jq -cse --arg verdicts "$2" '
    def note($max): type == "string" and length <= $max and test("[^[:space:]]");
    select(length == 1) | .[0] | select(type == "object") |
    .verdict as $verdict |
    select(($verdicts | split(" ") | index($verdict)) != null) |
    select(.summary | note(1200)) |
    select(.gotchas | type == "array" and length <= 3 and all(.[]; note(600)))
  ' "$1"
}

# Keep agent findings as plain text, even if the input includes Markdown.
markdown_text='def text:
  gsub("[[:space:][:cntrl:]]+"; " ") | gsub("^ +| +$"; "") |
  gsub("(?<mark>[!-/:-@\\[-`{-~])"; "\\\(.mark)");'

verdict=review
review_report=
reason='OpenCode did not produce a usable review.'
if [[ $REVIEW == success ]] &&
    review_report=$(read_report "$work/review.json" 'safe review failed' 2>/dev/null); then
  verdict=$(jq -r '.verdict' <<< "$review_report")
  reason='The update needs a maintainer review.'
fi
resolution_report=$(read_report "$work/resolution.json" 'resolved review' 2>/dev/null) || resolution_report=
report=${review_report:-$resolution_report}

status='Needs review'
case "$PLAN:$PREP:$verdict" in
  unsupported:*) reason='The update changes files outside the supported patch data or has an invalid version file.' ;;
  unresolved:*) reason='OpenCode could not produce a checked resolution. The upstream snapshot may still conflict.' ;;
  *:failure:*) reason='Fedora kernel prep failed. See the workflow log for the failing command.' ;;
  *:success:failed) reason='OpenCode found a problem that should block this update.' ;;
  candidate:success:safe)
    status='Approved'
    reason='Fedora kernel prep passed and OpenCode found no blockers.'
    echo 'approved=true' >> "$GITHUB_OUTPUT"
    ;;
esac

{
  printf '**Verdict: %s.** %s\n\n' "$status" "$reason"
  if [[ -n $report ]]; then
    printf '**Summary**\n\n'
    jq -r "$markdown_text .summary | text" <<< "$report"
    printf '\n**Gotchas**\n\n'
    jq -r "$markdown_text
      if .gotchas == [] then \"No update-specific gotchas reported.\"
      else .gotchas[] | \"- \" + text
      end
    " <<< "$report"
    printf '\n'
  fi

  if [[ -s $work/conflicted-files.txt ]]; then
    printf '**Conflicted patches**\n\n'
    while IFS= read -r file; do
      printf -- "- \`%s\`\n" "$file"
    done < "$work/conflicted-files.txt"
    printf '\n'
  fi

  if [[ -n $review_report && -n $resolution_report ]]; then
    printf '**How the conflict was resolved**\n\n'
    jq -r "$markdown_text .summary | text" <<< "$resolution_report"
    printf '\n'
  fi

  printf '**Checks**\n\n'
  case "$PREP" in
    success) printf -- "- Fedora kernel prep passed for \`%s\`.\n" "$(cat "$work/kernel-version.txt")" ;;
    failure) printf -- '- Fedora kernel prep did not pass.\n' ;;
    *) printf -- '- Fedora kernel prep did not run.\n' ;;
  esac
  printf -- '- Kernel compilation and hardware were not tested.\n\n'
  printf '[Workflow run](%s/%s/actions/runs/%s)\n' "$GITHUB_SERVER_URL" "$GITHUB_REPOSITORY" "$GITHUB_RUN_ID"
} > "$work/verdict.md"

cat "$work/verdict.md" >> "$GITHUB_STEP_SUMMARY"
