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
    if [ "$2" = "$3" ]; then echo "  ok   $1"; else echo "  FAIL $1: expected '$2', got '$3'"; fail=1; fi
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
[ -e "$DATA/$f" ] || exit 22
printf ")]}'\n"; cat "$DATA/$f"
STUB
# A stub sleep replaces the wait of --watch by the next state.
cat >"$WORK/bin/sleep" <<'STUB'
#!/usr/bin/env bash
[ ! -d "$DATA.next" ] || cp "$DATA.next"/* "$DATA"/
STUB
chmod +x "$WORK/bin/curl" "$WORK/bin/sleep"
export PATH="$WORK/bin:$PATH" DATA="$WORK/data"
mkdir "$DATA"

OWNER=1 REVIEWER=2
state() { # state <wip> <verified> <code-review> [status]
    jq -n --argjson wip "$1" --argjson v "$2" --argjson cr "$3" --arg s "${4:-NEW}" '{_number: 98922, status: $s,
        branch: "main", subject: "[FEATURE] X", work_in_progress: $wip, owner: {_account_id: 1},
        current_revision: "a3d42bf3030bd570", revisions: {a3d42bf3030bd570: {_number: 18, created: "2026-12-22 19:47:01.000000000"}},
        labels: {Verified: {all: [{_account_id: 52386, name: "core-ci", value: $v}]}, "Code-Review": {all: [{_account_id: 2, name: "R", value: $cr}]}}}' >"$DATA/detail"
}
comment() { # comment <id> <author> <unresolved> <minute> [in_reply_to]
    jq -n --arg id "$1" --argjson a "$2" --argjson u "$3" --arg m "$4" --arg r "${5:-}" \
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
state true 0 0
bash "$STATUS" 98922 --watch --interval 5 --max-wait 1 >/dev/null 2>&1
check "--watch gives up with exit 3" 3 "$?"

rm "$DATA/detail"
bash "$STATUS" 98922 >/dev/null 2>&1
check "an unreadable change exits 2" 2 "$?"
bash "$STATUS" >/dev/null 2>&1
check "a missing change number exits 2" 2 "$?"

exit "$fail"
