#!/bin/sh
# Usage: compare-base.sh BASE-REF [PLAYWRIGHT-ARGS...]
#
# Runs ui-guard on the working tree against the baselines committed at
# BASE-REF (usually the merge base with the default branch), so every UI
# change the branch makes is reported, even when the branch also updated its
# own baselines. Prints Playwright's line report; exits nonzero on any change.
# Snapshot updates stay off even if PLAYWRIGHT-ARGS ask for them.
# Needs git, tar, and the repository's own npx and Playwright.
set -eu

[ $# -ge 1 ] || { echo "usage: compare-base.sh BASE-REF [PLAYWRIGHT-ARGS...]" >&2; exit 2; }
base=$1
shift

cd "$(git rev-parse --show-toplevel)"
dir=${UI_GUARD_DIR:-ui-guard}
[ -f "$dir/ui-guard.config.json" ] || { echo "no $dir/ui-guard.config.json in this repository" >&2; exit 2; }
git rev-parse --verify --quiet "$base^{commit}" >/dev/null || { echo "unknown commit: $base" >&2; exit 2; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM
mkdir -p "$tmp/$dir/baselines"
if git cat-file -e "$base:$dir/baselines" 2>/dev/null; then
	git archive -o "$tmp/baselines.tar" "$base" "$dir/baselines"
	tar -x -f "$tmp/baselines.tar" -C "$tmp"
fi

UI_GUARD_DIR="$PWD/$dir" UI_GUARD_BASELINE_DIR="$tmp/$dir/baselines" UI_GUARD_UPDATE=0 \
	npx playwright test -c playwright.ui-guard.config.ts --reporter=line "$@" --update-snapshots=none
