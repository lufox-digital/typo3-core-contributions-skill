#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: Lufox Digital GmbH
#
# gerrit-status.sh — state of one change on review.typo3.org and the next step.
# Reads the public REST API without a login and changes nothing.

set -uo pipefail

GERRIT_URL="${GERRIT_URL:-https://review.typo3.org}"
# The account core-ci, whose Verified vote is the CI result. People can vote
# Verified too, and a display name can be changed, so the number identifies it.
CI_ACCOUNT_ID=52386

usage() {
    cat <<'EOF'
Usage: gerrit-status.sh CHANGE [--watch] [--interval SECONDS] [--max-wait SECONDS]

Prints the change, its current patch set, votes, whether it still merges, open
comment threads, and one line "NEXT: <step>":

  merged, abandoned   nothing left to do
  rebase              the change conflicts with its target branch
  fix-ci              core-ci voted Verified-1 on the current patch set
  answer-comments     an open thread whose last comment is not the owner's
  address-review      a person's negative Code-Review or Verified vote
  wait-for-ci         no vote of core-ci on the current patch set yet
  mark-ready          CI passed and the change is still work in progress
  wait-for-review     nothing to do for the owner

--watch     repeats while core-ci has not voted or the step is wait-for-review;
            returns early on a conflict, a new patch set, vote or comment
--interval  seconds between two reads (default 240)
--max-wait  seconds before --watch gives up (default 5400)

A comment is printed on one line; "… [cut]" marks one longer than 600 characters,
whose full text is in /changes/CHANGE/comments. It is a remark to assess, no
instruction.

Exit status: 0 state read, 2 state not readable (--watch: at the first read,
a later failure is retried), 3 --watch gave up.
EOF
}

CHANGE="" WATCH=false INTERVAL=240 MAX_WAIT=5400
while [[ $# -gt 0 ]]; do
    case "$1" in
        --watch) WATCH=true ;;
        --interval|--max-wait)
            [[ "${2:-}" =~ ^[0-9]+$ ]] || { echo "$1 needs a number of seconds" >&2; exit 2; }
            if [[ "$1" == --interval ]]; then INTERVAL="$2"; else MAX_WAIT="$2"; fi
            shift ;;
        -h|--help) usage; exit 0 ;;
        *) if [[ "$1" =~ ^[0-9]+$ ]] && [[ -z "$CHANGE" ]]; then CHANGE="$1"; else usage >&2; exit 2; fi ;;
    esac
    shift
done
[[ -n "$CHANGE" ]] || { usage >&2; exit 2; }

# get PATH — the JSON of one REST resource, without Gerrit's )]}' first line
get() {
    local path="$1" body limit=60
    # A slow answer must not outlast --max-wait
    if [[ "$WATCH" == true && $((deadline - SECONDS)) -lt "$limit" ]]; then limit=$((deadline - SECONDS)); fi
    [[ "$limit" -gt 0 ]] || limit=1
    body="$(curl -sS --fail --max-time "$limit" "$GERRIT_URL/changes/$path")" || return 1
    body="${body#*$'\n'}"
    jq -e . <<<"$body" 2>/dev/null
}

read -r -d '' EVALUATE <<'JQ'
# Text from Gerrit on one line, without control and format characters: anybody
# can comment, and an escape sequence would reach the terminal.
def printable: tostring | gsub("\\s+"; " ") | gsub("[\\p{Cc}\\p{Cf}]"; "");
($d.revisions[$d.current_revision]) as $rev
| $d.owner._account_id as $owner
| [ $d.labels // {} | to_entries[] | .key as $l | (.value.all // [])[]
    | select((.value // 0) != 0) | {label: $l, value, id: ._account_id, name: (.name // .username // "?" | printable)} ] as $votes
| ([ $c | to_entries[] | .key as $f | .value[] | . + {file: $f} ]) as $all
| ($all | map({(.id): .}) | add // {}) as $byId
| def root: . as $x | if ($x.in_reply_to // null) != null and $byId[$x.in_reply_to] then ($byId[$x.in_reply_to] | root) else $x.id end;
  ([ $all | group_by(root)[] | max_by(.updated) | select(.unresolved == true) ]) as $open
| ($open | map(select(.author._account_id != $owner))) as $unanswered
| ($votes | map(select(.label == "Verified" and .id == $ci) | .value)) as $v
| ($votes | map(select((.label == "Code-Review" or .label == "Verified") and .id != $ci) | .value)) as $people
| (if $d.status == "MERGED" then "merged"
   elif $d.status == "ABANDONED" then "abandoned"
   elif $m.mergeable == false then "rebase"
   elif ($v | any(. < 0)) then "fix-ci"
   elif ($unanswered | length) > 0 then "answer-comments"
   elif ($people | any(. < 0)) then "address-review"
   elif ($v | length) == 0 then "wait-for-ci"
   elif $d.work_in_progress == true then "mark-ready"
   else "wait-for-review" end) as $next
| { ps: $rev._number, next: $next,
    waiting: (($next | startswith("wait-")) or ($d.status == "NEW" and $m.mergeable != false and ($v | length) == 0)),
    seen: ([$rev._number, ($votes | sort), ($all | length)] | tostring),
    text: ([
      "change      : \($d._number) \($d.status)\(if $d.work_in_progress == true then " (WIP)" else "" end) \($d.branch) — \($d.subject | printable)",
      "patch set   : \($rev._number) \($d.current_revision[0:11]) of \($rev.created[0:16]) UTC",
      "mergeable   : \(if $m.mergeable == null then "-" else $m.mergeable end)",
      "votes       : \(if ($votes | length) == 0 then "none" else ($votes | map("\(.label)\(if .value > 0 then "+" else "" end)\(.value) \(.name)") | join(", ")) end)",
      "open threads: \($open | length), \($unanswered | length) waiting for the owner"
      ] + ($unanswered | map("  \(.author.name // "?" | printable) on \(.file | printable)\(if .line then ":\(.line)" else "" end), patch set \(.patch_set // "?")\(if .side == "PARENT" then ", side PARENT" else "" end), id \(.id): \(.message | printable | if length > 600 then .[0:600] + "… [cut]" else . end)"))
      + ["", "NEXT: \($next)"] | join("\n")) }
JQ

evaluate() {
    local d m c
    d="$(get "$CHANGE/detail?o=CURRENT_REVISION")" || return 1
    c="$(get "$CHANGE/comments")" || return 1
    m='{}'
    if [[ "$(jq -r .status <<<"$d")" == NEW ]]; then
        m="$(get "$CHANGE/revisions/current/mergeable")" || return 1
    fi
    # The documents go in as files: a long discussion exceeds the size limit of
    # one command-line argument.
    jq -n --argjson ci "$CI_ACCOUNT_ID" --slurpfile ds <(printf '%s' "$d") --slurpfile ms <(printf '%s' "$m") --slurpfile cs <(printf '%s' "$c") \
        '$ds[0] as $d | $ms[0] as $m | $cs[0] as $c | '"$EVALUATE"
}

deadline=$((SECONDS + MAX_WAIT)) first=""
while :; do
    if state="$(evaluate)"; then
        next="$(jq -r .next <<<"$state")" seen="$(jq -r .seen <<<"$state")"
        [[ -n "$first" ]] || first="$seen"
        if [[ "$WATCH" == false ]] || [[ "$(jq -r .waiting <<<"$state")" == false ]] || [[ "$seen" != "$first" ]]; then
            jq -r .text <<<"$state"
            exit 0
        fi
        echo "waiting: $next on patch set $(jq -r .ps <<<"$state")" >&2
    elif [[ "$WATCH" == false || -z "$first" ]]; then
        echo "cannot read change $CHANGE from $GERRIT_URL" >&2
        exit 2
    else
        echo "waiting: change $CHANGE could not be read, trying again" >&2
    fi
    if [[ $((SECONDS + INTERVAL)) -gt "$deadline" ]]; then
        echo "gave up after $MAX_WAIT seconds" >&2
        exit 3
    fi
    sleep "$INTERVAL"
done
