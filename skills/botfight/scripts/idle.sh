#!/bin/sh
# Decide whether a botfight loop has gone idle.
#
#   idle.sh OWNER/REPO PR-NUMBER STARTED DURATION
#
# STARTED is the loop's ISO-8601 UTC start (2026-01-02T03:04:05Z). DURATION is
# the idle window, such as 30m, 1h, 1h30m, or 90s, or "off". Needs gh, awk, and
# sort, and runs pr-activity.sh from its own directory.
#
# Last activity is the newest of: STARTED; the time the current head was pushed;
# and every inline review comment or top-level comment classed "bot" or
# "reviewer". Fixer replies, formatter and retro comments, and human comments
# never count. Reviews count only through their inline comments, so a review
# that reports zero findings does not reset the clock.
#
# Prints three lines:
#   last_activity=<ISO-8601>
#   idle_seconds=<seconds since last activity>
#   idle=yes|no

set -eu

if [ $# -ne 4 ]; then
  echo "usage: $0 OWNER/REPO PR-NUMBER STARTED DURATION" >&2
  exit 2
fi
case $3 in
  [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z) ;;
  *) echo "idle.sh: STARTED must look like 2026-01-02T03:04:05Z, got '$3'" >&2; exit 2 ;;
esac
case $4 in
  off) window=off ;;
  *[!0-9hms]*|'') echo "idle.sh: DURATION must look like 30m, 1h30m, or off, got '$4'" >&2; exit 2 ;;
  *) window=$(printf '%s\n' "$4" | awk '{
       s = 0; rest = $0
       while (match(rest, /^[0-9]+[hms]/)) {
         n = substr(rest, 1, RLENGTH - 1) + 0; u = substr(rest, RLENGTH, 1)
         s += n * (u == "h" ? 3600 : u == "m" ? 60 : 1); rest = substr(rest, RLENGTH + 1)
       }
       if (rest != "" || s == 0) exit 1
       print s }') || { echo "idle.sh: bad DURATION '$4'" >&2; exit 2; } ;;
esac

# Fetch before awk: POSIX sh has no pipefail, so fetch failures must stop here.
activity=$(sh "$(dirname "$0")/pr-activity.sh" --tsv "$1" "$2")
now=$(date -u +%s)

printf '%s\n' "$activity" | awk -F '\t' -v started="$3" -v now="$now" -v window="$window" '
  # Seconds since the epoch for 2026-01-02T03:04:05Z (days-from-civil).
  function epoch(ts,   y, m, d, era, yoe, doy, doe) {
    y = substr(ts, 1, 4) + 0; m = substr(ts, 6, 2) + 0; d = substr(ts, 9, 2) + 0
    if (m <= 2) y--
    era = int(y / 400); yoe = y - era * 400
    doy = int((153 * (m > 2 ? m - 3 : m + 9) + 2) / 5) + d - 1
    doe = yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy
    return (era * 146097 + doe - 719468) * 86400 \
      + substr(ts, 12, 2) * 3600 + substr(ts, 15, 2) * 60 + substr(ts, 18, 2)
  }
  BEGIN { last = started }
  $1 == "pr" && $4 > last { last = $4 }
  ($1 == "thread-comment" || $1 == "comment") && ($2 == "bot" || $2 == "reviewer") && $4 > last { last = $4 }
  END {
    secs = now - epoch(last)
    print "last_activity=" last
    print "idle_seconds=" secs
    print "idle=" (window != "off" && secs >= window ? "yes" : "no")
  }'
