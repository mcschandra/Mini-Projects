#!/usr/bin/env bash

# Purpose: pull updates from all Git repositories directly inside a directory.
# Usage:   ./pull_all_repos.sh [base-directory]
# Default: the current directory is used when no argument is provided.
# Behavior: only direct child directories are scanned; nested repositories are ignored.
set -u

# Resolve the directory to scan.
BASE_DIR=${1:-.}

if [[ ! -d "$BASE_DIR" ]]; then
    printf 'Error: directory not found: %s\n' "$BASE_DIR" >&2
    exit 1
fi

BASE_DIR=$(cd "$BASE_DIR" && pwd) || exit 1
failed=0
found=0

# Scan direct child directories.
# Null-delimited output safely supports directory names containing spaces.
while IFS= read -r -d '' repo; do
    # Skip directories that do not contain a .git entry.
    [[ -e "$repo/.git" ]] || continue

    found=$((found + 1))
    printf '\n==> Pulling %s\n' "$repo"

    # git -C runs the pull in each repository without changing this script's working directory.
    if ! git -C "$repo" pull; then
        printf 'Error: pull failed in %s\n' "$repo" >&2
        failed=$((failed + 1))
    fi
done < <(find "$BASE_DIR" -mindepth 1 -maxdepth 1 -type d -print0)

# Report the final result and exit status.
if (( found == 0 )); then
    printf 'No Git repositories found directly under %s\n' "$BASE_DIR"
elif (( failed > 0 )); then
    printf '\nCompleted with %d failed pull(s) out of %d repository/repositories.\n' "$failed" "$found" >&2
    exit 1
else
    printf '\nSuccessfully pulled %d repository/repositories.\n' "$found"
fi
