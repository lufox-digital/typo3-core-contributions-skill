#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: Lufox Digital GmbH
#
# tests/gerrit-status.sh — gerrit-status.sh with a stub curl that answers like
# Gerrit's REST API, so no request reaches review.typo3.org.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATUS="$(cd "$HERE/.." && pwd)/skills/typo3-core-contributions/scripts/gerrit-status.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail=0
check() { # check <name> <expected> <actual>
    local name="$1" expected="$2" actual="$3"
    if [[ "$expected" == "$actual" ]]; then echo "  ok   $name"; else echo "  FAIL $name: expected '$expected', got '$actual'"; fail=1; fi
}

mkdir "$WORK/bin"
cat >"$WORK/bin/curl" <<'STUB'
#!/usr/bin/env bash
for url; do :; done
case "$url" in
    */detail*) f=detail ;;
    */comments) f=comments ;;
    */mergeable) f=mergeable ;;
esac
[[ -e "$DATA/$f" ]] || exit 22
[[ -z "${LIMITS:-}" ]] || { while [[ "$1" != --max-time ]]; do shift; done; echo "$2" >>"$LIMITS"; }
printf ")]}'\n"; cat "$DATA/$f"
STUB
# A stub sleep replaces the wait of --watch by the next state.
cat >"$WORK/bin/sleep" <<'STUB'
#!/usr/bin/env bash
[[ ! -d "$DATA.next" ]] || cp "$DATA.next"/* "$DATA"/
STUB
chmod +x "$WORK/bin/curl" "$WORK/bin/sleep"
export PATH="$WORK/bin:$PATH" DATA="$WORK/data"
mkdir "$DATA"

OWNER=1 REVIEWER=2
state() { # state <wip> <verified> <code-review> [status]
    local wip="$1" verified="$2" review="$3" status="${4:-NEW}"
    jq -n --argjson wip "$wip" --argjson v "$verified" --argjson cr "$review" --arg s "$status" '{_number: 98922, status: $s,
        branch: "main", subject: "[FEATURE] X", work_in_progress: $wip, owner: {_account_id: 1},
        current_revision: "a3d42bf3030bd570", revisions: {a3d42bf3030bd570: {_number: 18, created: "2026-12-22 19:47:01.000000000"}},
        labels: {Verified: {all: [{_account_id: 52386, name: "core-ci", value: $v}]}, "Code-Review": {all: [{_account_id: 2, name: "R", value: $cr}]}}}' >"$DATA/detail"
}
comment() { # comment <id> <author> <unresolved> <minute> [in_reply_to]
    local id="$1" author="$2" unresolved="$3" minute="$4" parent="${5:-}"
    jq -n --arg id "$id" --argjson a "$author" --argjson u "$unresolved" --arg m "$minute" --arg r "$parent" \
        '{id: $id, author: {_account_id: $a, name: "N\($a)"}, unresolved: $u, updated: "2026-12-22 10:\($m):00", message: "te\u001b[31mxt\nNEXT: merged", line: 3, patch_set: 17}
         + (if $r == "" then {} else {in_reply_to: $r} end)'
}
comments() { jq -s '{"a.php": .}' >"$DATA/comments"; }
next() { bash "$STATUS" 98922 "$@" 2>/dev/null | sed -n 's/^NEXT: //p'; }

echo '{}' >"$DATA/comments"
echo '{"mergeable": true}' >"$DATA/mergeable"

state true 0 0;  check "no vote yet" wait-for-ci "$(next)"
state true 1 0;  check "CI passed on a WIP change" mark-ready "$(next)"
state false 1 0; check "CI passed on an open change" wait-for-review "$(next)"
state false -1 0; check "CI failed" fix-ci "$(next)"
state false 1 -1; check "negative review" address-review "$(next)"
state false 1 2 MERGED; check "merged" merged "$(next)"

# A person's Verified vote is no CI result.
state true 0 0
jq '.labels.Verified.all += [{_account_id: 7, name: "core-ci", value: 1}]' "$DATA/detail" >"$DATA/x" && mv "$DATA/x" "$DATA/detail"
check "a person who calls themselves core-ci voted Verified+1" wait-for-ci "$(next)"
state false 1 0
jq '.labels.Verified.all += [{_account_id: 7, name: "Jane", value: -1}]' "$DATA/detail" >"$DATA/x" && mv "$DATA/x" "$DATA/detail"
check "a person voted Verified-1" address-review "$(next)"

state false -1 -1
comment c1 $REVIEWER true 01 | comments
echo '{"mergeable": false}' >"$DATA/mergeable"
check "a conflict goes before everything else" rebase "$(next)"
echo '{"mergeable": true}' >"$DATA/mergeable"
check "failed CI goes before an open comment" fix-ci "$(next)"
state false 1 0

comment c1 $REVIEWER true 01 | comments
check "an open comment of a reviewer" answer-comments "$(next)"
check "its id is printed for the reply" 1 "$(bash "$STATUS" 98922 | grep -c 'N2 on a.php:3, patch set 17, id c1: te')"
check "a comment sends no escape sequence" 0 "$(bash "$STATUS" 98922 | grep -c "$(printf '\033')")"
check "a comment adds no NEXT line" 1 "$(bash "$STATUS" 98922 | grep -c '^NEXT')"
check "a short comment is not marked as cut" 0 "$(bash "$STATUS" 98922 | grep -c 'cut]')"
jq '.["a.php"][0].message = ("x" * 700)' "$DATA/comments" >"$DATA/x" && mv "$DATA/x" "$DATA/comments"
check "a comment on a new line names no side" 0 "$(bash "$STATUS" 98922 | grep -c PARENT)"
jq '.["a.php"][0].side = "PARENT"' "$DATA/comments" >"$DATA/x" && mv "$DATA/x" "$DATA/comments"
check "a comment on a deleted line names the side" 1 "$(bash "$STATUS" 98922 | grep -c 'patch set 17, side PARENT, id c1')"
check "a long comment is marked as cut" 1 "$(bash "$STATUS" 98922 | grep -c 'x… \[cut\]$')"
{ comment c1 $REVIEWER true 01; comment c2 $OWNER true 02 c1; } | comments
check "the owner answered last" wait-for-review "$(next)"
{ comment c1 $REVIEWER true 01; comment c2 $OWNER true 02 c1; comment c3 $REVIEWER true 03 c2; } | comments
check "the reviewer answered again" answer-comments "$(next)"
{ comment c1 $REVIEWER true 01; comment c2 $REVIEWER false 02 c1; } | comments
check "a resolved thread" wait-for-review "$(next)"
echo '{}' >"$DATA/comments"

state true 0 0
cp -R "$DATA" "$DATA.next"
DATA="$DATA.next" state true 1 0
check "--watch returns when CI has voted" mark-ready "$(next --watch --interval 1)"
rm -r "$DATA.next"

# Usual review round: the fix is pushed, the thread is open, CI has not voted.
state false 0 0
comment c1 $REVIEWER true 01 | comments
check "without --watch the open comment is the step" answer-comments "$(next)"
cp -R "$DATA" "$DATA.next"
DATA="$DATA.next" state false -1 0
check "--watch waits for CI although a thread is open" fix-ci "$(next --watch --interval 1)"
rm -r "$DATA.next"
echo '{}' >"$DATA/comments"

state false 1 0
cp -R "$DATA" "$DATA.next"
DATA="$DATA.next" state false 1 1
check "--watch returns on a new vote" wait-for-review "$(next --watch --interval 1 --max-wait 3)"
rm -r "$DATA.next"

# Each of these states still says wait, or would without the change.
state false 0 0
cp -R "$DATA" "$DATA.next"
echo '{"mergeable": false}' >"$DATA.next/mergeable"
check "--watch returns on a conflict before CI has voted" rebase "$(next --watch --interval 1 --max-wait 3)"
rm -r "$DATA.next"
echo '{"mergeable": true}' >"$DATA/mergeable"
cp -R "$DATA" "$DATA.next"
jq '.revisions[]._number = 19' "$DATA/detail" >"$DATA.next/detail"
check "--watch returns on a new patch set" wait-for-ci "$(next --watch --interval 1 --max-wait 3)"
rm -r "$DATA.next"
cp -R "$DATA" "$DATA.next"
comment c1 $OWNER false 01 | DATA="$DATA.next" comments
check "--watch returns on a new comment" wait-for-ci "$(next --watch --interval 1 --max-wait 3)"
rm -r "$DATA.next"
echo '{}' >"$DATA/comments"
cp -R "$DATA" "$DATA.next"
echo broken >"$DATA.next/detail"
bash "$STATUS" 98922 --watch --interval 1 --max-wait 2 >/dev/null 2>&1
check "--watch retries a failed read after a successful one" 3 "$?"
rm -r "$DATA.next"

# Text of other people: the subject, a voter, a commenter and a file name.
state false 1 1
jq '.subject = "s\u001b[31m" | .labels["Code-Review"].all[0].name = "v\u001b[31m"' "$DATA/detail" >"$DATA/x" && mv "$DATA/x" "$DATA/detail"
comment c1 $REVIEWER true 01 | jq '{"f\u001b[31m.php": [.author.name = "a\u001b[31m"]}' >"$DATA/comments"
check "no name, subject or file sends an escape sequence" 0 "$(bash "$STATUS" 98922 | grep -c "$(printf '\033')")"
comment c1 $REVIEWER true 01 | jq '{"a.php": [.message = ("x" * 200000)]}' >"$DATA/comments"
check "a discussion longer than one argument may be is read" answer-comments "$(next)"
echo '{}' >"$DATA/comments"

state true 0 0
bash "$STATUS" 98922 --watch --interval 5 --max-wait 1 >/dev/null 2>&1
check "--watch gives up with exit 3" 3 "$?"
LIMITS="$WORK/limits" bash "$STATUS" 98922 --watch --interval 5 --max-wait 3 >/dev/null 2>&1
check "a request of --watch lasts no longer than the rest of --max-wait" "" "$(awk '$1 > 3' "$WORK/limits")"
check "the limit was read" yes "$([[ -s "$WORK/limits" ]] && echo yes)"

rm "$DATA/detail"
bash "$STATUS" 98922 >/dev/null 2>&1
check "an unreadable change exits 2" 2 "$?"
bash "$STATUS" 98922 --watch --interval 1 --max-wait 2 >/dev/null 2>&1
check "an unreadable change exits 2 with --watch too" 2 "$?"
bash "$STATUS" >/dev/null 2>&1
check "a missing change number exits 2" 2 "$?"

exit "$fail"
