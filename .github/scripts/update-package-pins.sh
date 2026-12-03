#!/usr/bin/env bash
set -euo pipefail

: "${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"
: "${FEDORA_CI:?FEDORA_CI is required}"
if [[ -n $(git status --porcelain) ]]; then
  printf 'Package pin updates require a clean checkout.\n' >&2
  exit 1
fi

kernel_pins=(kernel/version kernel/linux-t2-patches)
fan_pin=t2fanrd/t2fanrd.spec
max_attempts=3

git fetch --no-tags origin main
for ((attempt = 1; attempt <= max_attempts; attempt++)); do
  base=$(git rev-parse FETCH_HEAD)
  git switch --detach "$base"
  git submodule sync --recursive
  git submodule update --init --recursive --checkout

  update_failed=false
  # Keep files written by the container writable by the runner on the next attempt.
  if ! docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp \
    -v "$PWD:/repo" -w /repo "$FEDORA_CI" bash .github/scripts/update-kernel.sh; then
    update_failed=true
    git restore --recurse-submodules -- "${kernel_pins[@]}"
  fi
  if ! bash .github/scripts/update-fan.sh; then
    update_failed=true
    git restore -- "$fan_pin"
  fi

  git add -- "${kernel_pins[@]}" "$fan_pin"
  if ! git diff --cached --quiet; then
    git -c user.name='github-actions[bot]' \
      -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
      commit -m 'build: update package source pins'
    if git push origin HEAD:refs/heads/main; then
      break
    fi
  fi

  # Even with no pin changes, COPR should submit from the latest checked revision.
  git fetch --no-tags origin main
  if [[ $(git rev-parse FETCH_HEAD) == "$base" ]]; then
    # If the push failed without main moving, leave the real push error visible.
    [[ $(git rev-parse HEAD) == "$base" ]] || exit 1
    break
  fi
  if ((attempt == max_attempts)); then
    printf 'main kept changing during package pin updates after %d attempts.\n' "$attempt" >&2
    exit 1
  fi
  printf 'main changed during package pin updates; recalculating from the new tip.\n'
done

printf 'update-failed=%s\n' "$update_failed" >> "$GITHUB_OUTPUT"
