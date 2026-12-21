#!/bin/sh
# Print the PRs that may carry an earlier retro comment, newest first.
#
#   retros.sh OWNER/REPO [LIMIT]
#
# Needs only gh (authenticated). Searches the repository's PRs for comments
# holding the words of the retro footer and prints one PR number per line,
# most recently updated first, at most LIMIT (default 10, up to 50).
#
# The search matches text, so anyone's comment can put a PR on this list. A
# PR here is only a candidate: read it with ../../botfight/scripts/pr-activity.sh
# and trust a comment as a retro by its class there, never by this listing.

set -eu

if [ $# -lt 1 ] || [ $# -gt 2 ]; then
  echo "usage: $0 OWNER/REPO [LIMIT]" >&2
  exit 2
fi
case $1 in
  */*/*|/*|*/) echo "retros.sh: expected OWNER/REPO, got '$1'" >&2; exit 2 ;;
  */*) owner=${1%%/*} name=${1#*/} ;;
  *) echo "retros.sh: expected OWNER/REPO, got '$1'" >&2; exit 2 ;;
esac
# The names go into a search string inside a JSON body, so allow only the
# characters GitHub allows in them.
case $owner$name in
  *[!A-Za-z0-9._-]*) echo "retros.sh: expected OWNER/REPO, got '$1'" >&2; exit 2 ;;
esac
limit=${2:-10}
case $limit in
  ''|*[!0-9]*) echo "retros.sh: expected a number for LIMIT, got '$limit'" >&2; exit 2 ;;
esac
if [ "$limit" -lt 1 ] || [ "$limit" -gt 50 ]; then
  echo "retros.sh: LIMIT must be from 1 to 50, got '$limit'" >&2
  exit 2
fi

body=$(mktemp)
trap 'rm -f "$body"' EXIT
cat > "$body" <<EOF
{"query":"query(\$q:String!,\$n:Int!){search(query:\$q,type:ISSUE,first:\$n){nodes{... on PullRequest{number}}}}","variables":{"q":"repo:$owner/$name is:pr in:comments \\"botfight retro\\" sort:updated-desc","n":$limit}}
EOF

gh api graphql --input "$body" --jq '.data.search.nodes[] | .number // empty'
