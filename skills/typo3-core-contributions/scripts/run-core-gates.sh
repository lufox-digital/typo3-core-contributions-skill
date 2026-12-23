#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: Lufox Digital GmbH
#
# run-core-gates.sh — runs the integrity checks of the Core pre-merge pipeline
# on a local checkout. The list comes from Build/gitlab-ci/pre-merge/
# integrity.yml of that checkout, so it is the list of its own branch.
#
# Unit and functional tests are not part of integrity.yml: run them yourself.

set -uo pipefail

usage() {
    cat <<'EOF'
Usage: run-core-gates.sh [--list] [--all] [-b docker|podman] [CORE_DIR]

  --list   print what would run and what is skipped, run nothing
  --all    run every check, also those the last commit does not touch
  -b NAME  container runtime, handed to runTests.sh
  CORE_DIR TYPO3 Core checkout (default: current directory)

Checks run on the last commit (HEAD~1..HEAD) and need a clean checkout: the Core
suite checkCharsets resets composer.json and composer.lock and stages every
untracked file, and checkGruntClean deletes and rebuilds tracked .js files. With
uncommitted or untracked files this script stops first.
It deletes typo3/sysext/*/Documentation-GENERATED-temp, the rendered manuals.
Exit status: 0 all passed, 1 a check failed, 2 the checks could not run.
EOF
}

LIST=false ALL=false RUNTIME="" DIR="."
while [[ $# -gt 0 ]]; do
    case "$1" in
        --list) LIST=true ;;
        --all) ALL=true ;;
        -b) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; RUNTIME="$2"; shift ;;
        -h|--help) usage; exit 0 ;;
        -*) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
        *) DIR="$1" ;;
    esac
    shift
done

cd "$DIR" 2>/dev/null || { echo "no such directory: $DIR" >&2; exit 2; }
JOBS="Build/gitlab-ci/pre-merge/integrity.yml"
[[ -f "$JOBS" ]] && [[ -f Build/Scripts/runTests.sh ]] || {
    echo "$PWD has no $JOBS or no Build/Scripts/runTests.sh: not a TYPO3 Core checkout" >&2; exit 2; }
CHANGED="$(git diff --name-only HEAD~1 HEAD)" || { echo "cannot read the last commit" >&2; exit 2; }
# --untracked-files=all: status.showUntrackedFiles=no would hide a file that is staged later
DIRTY="$(git status --porcelain --untracked-files=all)" || { echo "cannot read the state of the checkout" >&2; exit 2; }
if [[ "$LIST" == false ]] && [[ -n "$DIRTY" ]]; then
    echo "commit or remove these first, a check would reset or stage them:" >&2
    echo "$DIRTY" >&2
    if [[ -n "$(git diff --name-only --diff-filter=D HEAD)" ]]; then
        echo "A failed checkGruntClean leaves tracked .js files deleted. To get deleted files back:" >&2
        echo "    git diff -z --name-only --diff-filter=D HEAD | xargs -0 git restore --staged --worktree --" >&2
    fi
    exit 2
fi
# A CI checkout is fresh. Here checkRstRenderingChanged leaves the rendered manual
# behind, and checkFilePathLength fails on its long paths in the next run.
[[ "$LIST" == true ]] || rm -rf typo3/sysext/*/Documentation-GENERATED-temp
touches() { local pattern="$1"; grep -qE "$pattern" <<<"$CHANGED"; }

# needed SUITE — false when the last commit cannot affect the check
needed() {
    local suite="$1"
    [[ "$ALL" == true ]] && return 0
    case "$suite" in
        # Always, as in CI: a rebase or a branch switch changes composer.lock
        # below the last commit, and phpstan then runs with old packages.
        composerInstall) return 0 ;;
        composer*|checkComposer) touches '(^|/)composer(\.dist)?\.(json|lock)$' ;;
        checkGruntClean|lintScss|lintTypescript) touches '^Build/|\.(ts|scss|js|css)$' ;;
        lintHtml) touches '^Build/|\.html$|^\.editorconfig$' ;;
        checkRstRenderingChanged) touches '/Documentation/|^Build/Scripts/runTests\.sh$' ;;
        *) return 0 ;;
    esac
}

mapfile -t LINES < <(sed -nE 's/^[[:space:]]*-[[:space:]]+(\.\/)?Build\/Scripts\/runTests\.sh[[:space:]]+(.*[^[:space:]])[[:space:]]*$/\2/p' "$JOBS" | awk '!seen[$0]++')
[[ "${#LINES[@]}" -gt 0 ]] || { echo "found no runTests.sh call in $JOBS" >&2; exit 2; }

LOGS=""
[[ "$LIST" == true ]] || LOGS="$(mktemp -d "${TMPDIR:-/tmp}/core-gates.XXXXXX")" || { echo "cannot create a directory for the logs" >&2; exit 2; }
runtime=()
[[ -z "$RUNTIME" ]] || runtime=(-b "$RUNTIME")
failed=0 ran=0 skipped=0

run() { # run <arguments of runTests.sh as one string>
    local call="$1" args log
    read -ra args <<<"$call"
    log="$LOGS/$ran-$(tr -c 'A-Za-z0-9\n' '_' <<<"$call").log"
    ran=$((ran + 1))
    if CI=true Build/Scripts/runTests.sh "${runtime[@]}" "${args[@]}" </dev/null >"$log" 2>&1; then
        echo "ok    $call"
    else
        echo "FAIL  $call — $log"
        failed=$((failed + 1))
    fi
}

for line in "${LINES[@]}"; do
    suite="$(sed -nE 's/.*-s[[:space:]]+([A-Za-z]+).*/\1/p' <<<"$line")"
    if ! needed "$suite"; then
        echo "skip  $line — not touched by the last commit"
        skipped=$((skipped + 1))
        continue
    fi
    if [[ "$LIST" == true ]]; then echo "run   $line"; else run "$line"; fi
done

[[ "$LIST" == true ]] && exit 0
echo "$ran run, $failed failed, $skipped skipped. Unit and functional tests are not included."
[[ "$failed" -eq 0 ]]
