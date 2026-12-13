#!/bin/sh
# Print the PR stack that contains a PR, bottom to top.
#
#   stack.sh OWNER/REPO PR-NUMBER
#
# Needs only gh (authenticated), awk, and sort. A stack is the set of PRs
# linked head-to-base: a PR whose base branch is another PR's head sits on top
# of it. GitHub retargets a child PR to the default branch when its parent
# merges and the parent's branch is deleted, so each PR's stack base is its
# current base unless that is the default branch, in which case it is the base
# the PR had before its most recent base change.
#
# Output is tab-separated, one PR per line, ordered by depth then number:
#   NUMBER  STATE  DEPTH  HEAD  STACK-BASE
# STATE is OPEN, CLOSED, or MERGED; DEPTH 0 is the bottom of the stack.
# Only the 100 most recently created same-repository PRs are considered.

set -eu

if [ $# -ne 2 ]; then
  echo "usage: $0 OWNER/REPO PR-NUMBER" >&2
  exit 2
fi

case $1 in
  */*) owner=${1%%/*} name=${1#*/} ;;
  *) echo "stack.sh: expected OWNER/REPO, got '$1'" >&2; exit 2 ;;
esac
target=$2

body=$(mktemp)
trap 'rm -f "$body"' EXIT
cat > "$body" <<EOF
{"query":"query(\$owner:String!,\$name:String!){repository(owner:\$owner,name:\$name){defaultBranchRef{name} pullRequests(first:100,orderBy:{field:CREATED_AT,direction:DESC}){nodes{number state isCrossRepository headRefName baseRefName timelineItems(itemTypes:[BASE_REF_CHANGED_EVENT],last:1){nodes{... on BaseRefChangedEvent{previousRefName}}}}}}}","variables":{"owner":"$owner","name":"$name"}}
EOF

# Fetch before the pipeline: POSIX sh has no pipefail, so a gh failure inside
# the pipeline would be masked. With set -e, a failing command substitution in
# an assignment exits here instead.
rows=$(gh api graphql --input "$body" --jq '
  .data.repository.defaultBranchRef.name as $default
  | .data.repository.pullRequests.nodes[]
  | select(.isCrossRepository | not)
  | [.number, .state, .headRefName,
     (if .baseRefName == $default and (.timelineItems.nodes | length) > 0
      then .timelineItems.nodes[0].previousRefName
      else .baseRefName end)]
  | @tsv')

stack=$(printf "%s\n" "$rows" |
awk -F '\t' -v OFS='\t' -v target="$target" '
  NF == 4 {
    n = $1; state[n] = $2; head[n] = $3; base[n] = $4; seen[n] = 1
    # A reused branch name maps to its newest PR.
    if (!($3 in by_head) || n + 0 > by_head[$3] + 0) by_head[$3] = n
  }
  END {
    if (!(target in seen)) {
      print "stack.sh: PR " target " is not among the 100 most recent same-repository PRs" > "/dev/stderr"
      exit 1
    }
    # Walk down to the bottom of the stack.
    bottom = target; guard = 0
    while ((base[bottom] in by_head) && by_head[base[bottom]] != bottom && guard++ < 100)
      bottom = by_head[base[bottom]]
    # Walk up from the bottom, breadth first, recording depth.
    depth[bottom] = 0; queue[1] = bottom; qn = 1
    for (qi = 1; qi <= qn; qi++) {
      p = queue[qi]
      for (c in seen)
        if (!(c in depth) && base[c] == head[p] && by_head[head[p]] == p) {
          depth[c] = depth[p] + 1; queue[++qn] = c
        }
    }
    for (qi = 1; qi <= qn; qi++) {
      n = queue[qi]
      print n, state[n], depth[n], head[n], base[n]
    }
  }
')

printf "%s\n" "$stack" | sort -t "$(printf '\t')" -k3,3n -k1,1n
