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
# Only the 100 most recently created PRs are considered. A PR from a fork
# stands alone: fork heads never join a stack. The stack holds the PR, the PRs
# below it, and every PR above it; siblings of the PRs below it are left out.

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
{"query":"query(\$owner:String!,\$name:String!){repository(owner:\$owner,name:\$name){defaultBranchRef{name} pullRequests(first:100,orderBy:{field:CREATED_AT,direction:DESC}){nodes{number state isCrossRepository headRefName baseRefName timelineItems(itemTypes:[BASE_REF_CHANGED_EVENT,AUTOMATIC_BASE_CHANGE_SUCCEEDED_EVENT],last:1){nodes{... on BaseRefChangedEvent{previousRefName} ... on AutomaticBaseChangeSucceededEvent{oldBase}}}}}}}","variables":{"owner":"$owner","name":"$name"}}
EOF

# Fetch before the pipeline: POSIX sh has no pipefail, so a gh failure inside
# the pipeline would be masked. With set -e, a failing command substitution in
# an assignment exits here instead. The first line is the default branch name.
rows=$(gh api graphql --input "$body" --jq '
  .data.repository.defaultBranchRef.name as $default
  | $default,
    (.data.repository.pullRequests.nodes[]
     | [.number, .state, .headRefName,
        (if .baseRefName == $default and (.timelineItems.nodes | length) > 0
         then (.timelineItems.nodes[0] | .previousRefName // .oldBase)
         else .baseRefName end),
        .isCrossRepository]
     | @tsv)')

stack=$(printf "%s\n" "$rows" |
awk -F '\t' -v OFS='\t' -v target="$target" '
  NR == 1 { def = $0; next }
  NF == 5 {
    n = $1
    # A fork head is never part of a stack; a fork target stands alone.
    if ($5 == "true" && n != target) next
    state[n] = $2; head[n] = $3; base[n] = $4; seen[n] = 1; cross[n] = $5
    # A reused branch name maps to its newest PR.
    if ($5 != "true" && (!($3 in by_head) || n + 0 > by_head[$3] + 0)) by_head[$3] = n
  }
  END {
    if (!(target in seen)) {
      print "stack.sh: PR " target " is not among the 100 most recent PRs" > "/dev/stderr"
      exit 1
    }
    if (cross[target] == "true") {
      print target, state[target], 0, head[target], base[target]
      exit
    }
    # Walk down from the target to the bottom, recording its ancestors. A base
    # that is the default branch ends the walk even when some PR (a promotion
    # PR, say) has the default branch as its head.
    chain[0] = target; on_chain[target] = 1; k = 0
    while (k < 100) {
      b = base[chain[k]]
      if (b == def || !(b in by_head) || (by_head[b] in on_chain)) break
      chain[++k] = by_head[b]; on_chain[chain[k]] = 1
    }
    qn = 0
    for (i = k; i >= 0; i--) { depth[chain[i]] = k - i; queue[++qn] = chain[i] }
    # Walk up from the target only, breadth first, so siblings of its
    # ancestors stay out. Branches above the target are all included.
    for (qi = qn; qi <= qn; qi++) {
      p = queue[qi]
      if (head[p] == def) continue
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
