#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: Lufox Digital GmbH
#
# tests/core-gates.sh — run-core-gates.sh against a small repository that has
# the layout of a TYPO3 Core checkout and a stub runTests.sh.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GATES="$(cd "$HERE/.." && pwd)/skills/typo3-core-contributions/scripts/run-core-gates.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null TMPDIR="$WORK"

fail=0
check() { # check <name> <expected> <actual>
    local name="$1" expected="$2" actual="$3"
    if [[ "$expected" == "$actual" ]]; then echo "  ok   $name"; else echo "  FAIL $name: expected '$expected', got '$actual'"; fail=1; fi
}

core="$WORK/core"
mkdir -p "$core/Build/gitlab-ci/pre-merge" "$core/Build/Scripts"
cat >"$core/Build/gitlab-ci/pre-merge/integrity.yml" <<'YML'
cgl pre-merge:
  script:
    - Build/Scripts/runTests.sh -s composerInstall -p 8.5
    - Build/Scripts/runTests.sh -s cglGit -n -p 8.5
integration pre-merge:
  script:
    - Build/Scripts/runTests.sh -s composerValidate -p 8.5
    - Build/Scripts/runTests.sh -s composerInstall -p 8.5
    - Build/Scripts/runTests.sh -s normalizeXliff -n -p 8.5
    - Build/Scripts/runTests.sh -s lintHtml
    - Build/Scripts/runTests.sh -s lintTypescript
    - Build/Scripts/runTests.sh -s lintScss
    - Build/Scripts/runTests.sh -s checkGruntClean
    - Build/Scripts/runTests.sh -s checkRstRenderingChanged
phpstan pre-merge:
  script:
    - Build/Scripts/runTests.sh -s phpstan -p 8.5  -- --no-progress
YML
cat >"$core/Build/Scripts/runTests.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s|' "$@" >>"$CALLS"; echo >>"$CALLS"
for a in "$@"; do [[ "$a" != "${FAIL_SUITE:-none}" ]] || exit 1; done
STUB
chmod +x "$core/Build/Scripts/runTests.sh"
export CALLS="$WORK/calls"
g() { git -C "$core" -c user.name=t -c user.email=t@example.org -c commit.gpgsign=false "$@" >/dev/null; }
printf 'vendor/\nDocumentation-GENERATED-temp\n' >"$core/.gitignore"
mkdir -p "$core/typo3/sysext/core/Documentation" && touch "$core/typo3/sysext/core/Documentation/Index.rst"
g init -q -b main && g add . && g commit -m base
echo x >"$core/a.php" && g add . && g commit -m php

: >"$CALLS"
out="$(bash "$GATES" --list "$core")"
check "--list exits 0" 0 "$?"
check "--list runs nothing" "" "$(cat "$CALLS")"
check "--list names a skipped check" 1 "$(grep -c '^skip  -s composerValidate' <<<"$out")"

out="$(bash "$GATES" -b docker "$core")"
check "all checks pass" 0 "$?"
check "installs the packages first, once, then runs each needed check" \
    "-b|docker|-s|composerInstall|-p|8.5|
-b|docker|-s|cglGit|-n|-p|8.5|
-b|docker|-s|normalizeXliff|-n|-p|8.5|
-b|docker|-s|phpstan|-p|8.5|--|--no-progress|" "$(cat "$CALLS")"

mkdir "$core/vendor"
: >"$CALLS"
FAIL_SUITE=normalizeXliff bash "$GATES" "$core" >"$WORK/out"
check "a failing check exits 1" 1 "$?"
check "the failing check is named" 1 "$(grep -c '^FAIL  -s normalizeXliff' "$WORK/out")"
check "the checks after it still run" 1 "$(grep -c phpstan "$CALLS")"
check "installs again although vendor exists" 1 "$(grep -c composerInstall "$CALLS")"

rendered="$core/typo3/sysext/core/Documentation-GENERATED-temp"
mkdir -p "$rendered"
bash "$GATES" --list "$core" >/dev/null
check "--list deletes no rendered manual" yes "$([[ -d "$rendered" ]] && echo yes)"
bash "$GATES" "$core" >/dev/null
check "a rendered manual of an earlier run is deleted" "" "$([[ -d "$rendered" ]] && echo yes)"
check "the source of the manual stays" yes "$([[ -f "$core/typo3/sysext/core/Documentation/Index.rst" ]] && echo yes)"

: >"$CALLS"
echo note >"$core/notes.txt"
bash "$GATES" "$core" >/dev/null 2>"$WORK/err"
check "an untracked file stops the run with exit 2" 2 "$?"
check "nothing ran" "" "$(cat "$CALLS")"
check "an untracked file is found although Git is told to hide it" 2 "$(git -C "$core" config status.showUntrackedFiles no; bash "$GATES" "$core" >/dev/null 2>&1; echo $?; git -C "$core" config --unset status.showUntrackedFiles)"
check "the file is named" 1 "$(grep -c 'notes.txt' "$WORK/err")"
rm "$core/notes.txt"
check "without a deleted file no restore is offered" 0 "$(grep -c 'git restore' "$WORK/err")"
# checkGruntClean leaves the deletions unstaged when npm fails, staged when grunt fails.
for staged in no yes; do
    rm "$core/a.php"
    [[ "$staged" == no ]] || g add -A
    bash "$GATES" "$core" >/dev/null 2>"$WORK/err"
    check "a deleted tracked file stops the run (staged: $staged)" 2 "$?"
    (cd "$core" && bash -c "$(grep 'git restore' "$WORK/err")")
    check "the printed command brings it back (staged: $staged)" "" "$(git -C "$core" status --porcelain)"
done

echo '<p/>' >"$core/a.html" && g add a.html && g commit -m html
check "an HTML change needs lintHtml" 1 "$(bash "$GATES" --list "$core" | grep -c '^run   -s lintHtml')"
needs() { # needs <changed file> <suite>...
    local path="$1" suite listed
    shift
    mkdir -p "$(dirname "$core/$path")" && echo x >"$core/$path" && g add . && g commit -m "$path"
    listed="$(bash "$GATES" --list "$core")"
    for suite; do check "$path needs $suite" 1 "$(grep -c "^run   -s $suite" <<<"$listed")"; done
}
needs composer.json composerValidate
needs composer.lock composerValidate
needs Build/composer/composer.dist.json composerValidate
needs .editorconfig lintHtml
needs a.ts lintTypescript checkGruntClean
needs a.scss lintScss checkGruntClean
needs Build/a.txt lintTypescript lintScss lintHtml checkGruntClean
needs typo3/sysext/core/Documentation/a.rst checkRstRenderingChanged
check "--all skips nothing" 0 "$(bash "$GATES" --all --list "$core" | grep -c '^skip')"

TMPDIR="$WORK/none" bash "$GATES" "$core" >/dev/null 2>&1
check "no directory for the logs exits 2" 2 "$?"
bash "$GATES" "$WORK" >/dev/null 2>&1
check "a directory that is no Core checkout exits 2" 2 "$?"

exit "$fail"
