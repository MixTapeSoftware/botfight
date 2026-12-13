#!/bin/sh
# Compute the SHA-256 fingerprints botfight uses to tell what it already did.
#
#   fingerprint.sh scope   < instruction-text   reviewer scope_id ("general" if empty)
#   fingerprint.sh body    < comment-body       a source revision (rev=)
#   fingerprint.sh sources OWNER/REPO PR-NUMBER  the formatter note digest
#
# "body" hashes stdin exactly, so pipe the body with no added newline. "scope"
# drops trailing newlines first, so the text can come from a quoted heredoc
# (<<'END'), which never expands $(...) or backticks in it. The sources digest hashes the PR's head SHA, then one
# "<id> <updated-at>" line per source, sorted, joined by newlines. Sources are
# inline comments, reviews, and top-level comments classed bot, fixer, or
# reviewer by pr-activity.sh (from this script's directory); formatter and
# retro comments, human comments, and empty review shells are not sources.
#
# Needs sha256sum, shasum, or openssl for hashing, and gh, awk, and sort for
# "sources". Prints lowercase hex.

set -eu

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d ' ' -f 1
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -d ' ' -f 1
  else openssl dgst -sha256 -r | cut -d ' ' -f 1
  fi
}

case ${1:-} in
  scope)
    text=$(cat)
    if [ -z "$text" ]; then echo general; else printf '%s' "$text" | sha256; fi ;;
  body)
    sha256 ;;
  sources)
    if [ $# -ne 3 ]; then echo "usage: $0 sources OWNER/REPO PR-NUMBER" >&2; exit 2; fi
    activity=$(sh "$(dirname "$0")/pr-activity.sh" --tsv "$2" "$3")
    head=$(printf '%s\n' "$activity" | awk -F '\t' '$1 == "pr" { print $3 }')
    lines=$(printf '%s\n' "$activity" |
      awk -F '\t' '$1 != "pr" && ($2 == "bot" || $2 == "fixer" || $2 == "reviewer") { print $6 " " $5 }' |
      LC_ALL=C sort)
    if [ -n "$lines" ]; then
      printf '%s\n%s' "$head" "$lines" | sha256
    else
      printf '%s' "$head" | sha256
    fi ;;
  *)
    echo "usage: $0 scope|body|sources ..." >&2; exit 2 ;;
esac
