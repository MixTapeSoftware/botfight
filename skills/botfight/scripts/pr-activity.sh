#!/bin/sh
# Print everything review has said on a PR, with every author classified.
#
#   pr-activity.sh [--tsv] OWNER/REPO PR-NUMBER
#
# Needs only gh (authenticated). Fetches every review thread (resolved and
# outdated included), every review, and every top-level comment, paginating
# each, and prints one JSON object per line:
#
#   {"kind":"pr", state, head, headPushedAt, defaultBranch, viewer}   (first line)
#   {"kind":"thread", id, resolved, outdated, path, line, class, comments:[...]}
#   {"kind":"review", id, url, author, class, association, state, commit,
#    submittedAt, updatedAt, inline, body}
#   {"kind":"comment", id, databaseId, url, author, class, association,
#    createdAt, updatedAt, body}
#
# Each thread comment has id, databaseId, url, author, class, association,
# createdAt, updatedAt, and body.
#
# An author's class is one of:
#   fixer, reviewer, formatter, retro  the viewer's own comment ending in that
#                                      botfight footer ("---" then
#                                      "🤖 botfight[ <role>] · ...")
#   bot            a Bot account, a login ending in [bot], or github-actions,
#                  vercel, or render
#   human          anyone else with write access (OWNER, MEMBER, COLLABORATOR)
#   outside-human  anyone else
# Markers (<!-- ... -->) after the footer are ignored. A review with an empty
# body only carries inline comments; its class is "none".
# A thread's class is "bot" when every comment in it is bot or a botfight
# role, and "human" otherwise.
#
# --tsv prints tab-separated lines instead, for awk, without bodies:
#   pr              STATE  HEAD  HEAD-PUSHED-AT  DEFAULT-BRANCH  VIEWER
#   thread-comment  CLASS  AUTHOR  CREATED-AT  UPDATED-AT  ID  -       URL  THREAD-ID
#   review          CLASS  AUTHOR  SUBMITTED-AT  UPDATED-AT  ID  INLINE  URL
#   comment         CLASS  AUTHOR  CREATED-AT  UPDATED-AT  ID  -       URL

set -eu

fmt=json
if [ "${1:-}" = --tsv ]; then fmt=tsv; shift; fi
if [ $# -ne 2 ]; then
  echo "usage: $0 [--tsv] OWNER/REPO PR-NUMBER" >&2
  exit 2
fi
case $1 in
  */*/*|/*|*/) echo "pr-activity.sh: expected OWNER/REPO, got '$1'" >&2; exit 2 ;;
  */*) owner=${1%%/*} name=${1#*/} ;;
  *) echo "pr-activity.sh: expected OWNER/REPO, got '$1'" >&2; exit 2 ;;
esac
case $2 in
  ''|*[!0-9]*) echo "pr-activity.sh: expected a PR number, got '$2'" >&2; exit 2 ;;
esac
number=$2

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Owner and name are passed as GraphQL variables; json-escape them anyway.
esc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
vars="\"owner\":\"$(esc "$owner")\",\"name\":\"$(esc "$name")\",\"number\":$number"

# jq helpers shared by every query. $viewer is filled in by sed below.
JQ_DEFS='
def footer_role:
  ((.body // "") | split("\n") | map(select(test("\\S"))))
  | until(length == 0 or (.[-1] | test("^\\s*<!--.*-->\\s*$") | not); .[:-1]) as $l
  | if ($l | length) >= 2 and ($l[-2] | test("^\\s*---\\s*$"))
    then ([$l[-1] | capture("^\\s*🤖 botfight(?: (?<r>reviewer|formatter|retro))? · ") | (.r // "fixer")] | .[0])
    else null end;
def class:
  (.author.login // "ghost") as $login
  | (if $login == "@VIEWER@" then footer_role else null end) as $role
  | if $role then $role
    elif .author.__typename == "Bot" or ($login | endswith("[bot]"))
         or ($login | IN("github-actions", "vercel", "render")) then "bot"
    elif .authorAssociation | IN("OWNER", "MEMBER", "COLLABORATOR") then "human"
    else "outside-human" end;
def emit:
  if "@FMT@" != "tsv" then tojson
  elif .kind == "pr" then ["pr", .state, .head, .headPushedAt, .defaultBranch, .viewer] | @tsv
  elif .kind == "thread" then .id as $t | .comments[]
    | ["thread-comment", .class, .author, .createdAt, .updatedAt, .id, "-", .url, $t] | @tsv
  elif .kind == "review" then ["review", .class, .author, .submittedAt, .updatedAt, .id, .inline, .url] | @tsv
  else ["comment", .class, .author, .createdAt, .updatedAt, .id, "-", .url] | @tsv end;
def item: {author: (.author.login // "ghost"), class: class, association: .authorAssociation};
'

AUTHOR='author{__typename login} authorAssociation'

# query FIELDS JQ: run one query, print its output lines.
query() {
  case $1 in
    *'$cursor'*) decl=',$cursor:String' cvar=",\"cursor\":$3" ;;
    *) decl='' cvar='' ;;
  esac
  printf '{"query":"query($owner:String!,$name:String!,$number:Int!%s){viewer{login} repository(owner:$owner,name:$name){defaultBranchRef{name} pullRequest(number:$number){%s}}}","variables":{%s%s}}' \
    "$decl" "$1" "$vars" "$cvar" > "$tmp/body.json"
  gh api graphql --input "$tmp/body.json" --jq "$(printf '%s' "$JQ_DEFS" | sed "s/@VIEWER@/$viewer/; s/@FMT@/$fmt/")$2"
}

# paginate CONNECTION-FIELDS JQ-FOR-NODES: follow pageInfo until the end.
paginate() {
  cursor=null
  while :; do
    out=$(query "$1" ".data.repository.pullRequest as \$pr | ($2), \"#cursor \" + (\$pr | .. | objects | select(has(\"pageInfo\")) | .pageInfo | if .hasNextPage then .endCursor else \"\" end)" "$cursor")
    printf '%s\n' "$out" | sed '/^#cursor /d'
    next=$(printf '%s\n' "$out" | sed -n 's/^#cursor //p' | tail -n 1)
    [ -n "$next" ] || break
    cursor="\"$next\""
  done
}

viewer=$(gh api user --jq .login)

query 'state headRefOid commits(last:1){nodes{commit{committedDate}}} timelineItems(itemTypes:[HEAD_REF_FORCE_PUSHED_EVENT],last:1){nodes{... on HeadRefForcePushedEvent{createdAt}}}' '
  .data as $d | $d.repository.pullRequest
  | {kind: "pr", state, head: .headRefOid,
     headPushedAt: ([.commits.nodes[0].commit.committedDate, (.timelineItems.nodes[0].createdAt // empty)] | max),
     defaultBranch: $d.repository.defaultBranchRef.name, viewer: $d.viewer.login}
  | emit' null

paginate "reviewThreads(first:50,after:\$cursor){pageInfo{hasNextPage endCursor} nodes{id isResolved isOutdated path line comments(first:100){nodes{id databaseId url $AUTHOR createdAt updatedAt body}}}}" '
  $pr.reviewThreads.nodes[]
  | (.comments.nodes | map(item + {id, databaseId, url, createdAt, updatedAt, body})) as $c
  | {kind: "thread", id, resolved: .isResolved, outdated: .isOutdated, path, line,
     class: (if all($c[]; .class | IN("bot", "fixer", "reviewer", "formatter", "retro")) then "bot" else "human" end),
     comments: $c}
  | emit'

paginate "reviews(first:100,after:\$cursor){pageInfo{hasNextPage endCursor} nodes{id url $AUTHOR state commit{oid} submittedAt updatedAt body comments{totalCount}}}" '
  $pr.reviews.nodes[]
  | {kind: "review", id, url} + item
    + {state, commit: .commit.oid, submittedAt, updatedAt, inline: .comments.totalCount, body}
  | if (.body // "") | test("\\S") | not then .class = "none" else . end
  | emit'

paginate "comments(first:100,after:\$cursor){pageInfo{hasNextPage endCursor} nodes{id databaseId url $AUTHOR createdAt updatedAt body}}" '
  $pr.comments.nodes[]
  | {kind: "comment", id, databaseId, url} + item + {createdAt, updatedAt, body}
  | emit'
