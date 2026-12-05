#!/usr/bin/env bash

set -u

BASE_DIR=${1:-.}

if [[ ! -d "$BASE_DIR" ]]; then
    printf 'Error: directory not found: %s\n' "$BASE_DIR" >&2
    exit 1
fi

BASE_DIR=$(cd "$BASE_DIR" && pwd) || exit 1
failed=0
found=0

while IFS= read -r -d '' repo; do
    [[ -e "$repo/.git" ]] || continue

    found=$((found + 1))
    printf '\n==> Pulling %s\n' "$repo"
    if ! git -C "$repo" pull; then
        printf 'Error: pull failed in %s\n' "$repo" >&2
        failed=$((failed + 1))
    fi
done < <(find "$BASE_DIR" -mindepth 1 -maxdepth 1 -type d -print0)

if (( found == 0 )); then
    printf 'No Git repositories found directly under %s\n' "$BASE_DIR"
elif (( failed > 0 )); then
    printf '\nCompleted with %d failed pull(s) out of %d repository/repositories.\n' "$failed" "$found" >&2
    exit 1
else
    printf '\nSuccessfully pulled %d repository/repositories.\n' "$found"
fi
