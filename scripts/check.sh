#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only

# The repository gate: every static check that must pass before a change may
# merge or be released. This is the single definition of the gate — CI calls it
# (.github/workflows/ci.yml) and a maintainer runs the same thing locally:
#
#     scripts/check.sh            skip missing tools with a warning
#     scripts/check.sh --strict   a missing tool fails (what CI uses)
#
# Nothing here builds the image; the smoke test for that lives in
# scripts/image-smoke-test.sh and runs in the image job.

set -eu

. "$(dirname "$0")/lib.sh"

strict=0

while [ "$#" -gt 0 ]; do
    case "$1" in
        --strict)
            strict=1
            ;;
        -h | --help)
            cat <<'EOF'
Usage: check.sh [--strict]

  --strict   treat a missing linter as a failure instead of a skip
EOF
            exit 0
            ;;
        *)
            die "unknown argument: $1"
            ;;
    esac
    shift
done

root=$(repo_root)
cd "$root"

git rev-parse --git-dir >/dev/null 2>&1 ||
    die "scripts/check.sh needs a git checkout (it enumerates tracked files)"

failures=0
skipped=0

pass() {
    printf '  ok   %s\n' "$*"
}

fail() {
    printf '  FAIL %s\n' "$*" >&2
    failures=$((failures + 1))
}

# Fail on the tool being absent in strict mode, warn and skip otherwise, and
# return non-zero either way so the caller can skip its check.
need() {
    have "$1" && return 0

    if [ "$strict" -eq 1 ]; then
        fail "$1 is required but not installed"
    else
        warn "$1 not installed, skipping $2"
        skipped=$((skipped + 1))
    fi
    return 1
}

# Files this repository actually ships as shell scripts.
#
# `.githooks/*` is included explicitly: git requires hooks to have fixed,
# extension-less names (commit-msg, pre-commit, ...), so they never match *.sh
# and would otherwise escape every shell check below despite being shell code.
shell_files() {
    git ls-files '*.sh'
    git ls-files '.githooks/*'
}

# --- shell syntax ----------------------------------------------------------

# Interpreter comes from the shebang: running `sh -n` over a bash script would
# happily accept constructs bash rejects, and vice versa.
check_shell_syntax() {
    bad=0

    for file in $(shell_files); do
        [ -f "$file" ] || continue

        interpreter=$(sed -n '1s/^#![[:space:]]*\([^[:space:]]*\).*/\1/p' "$file")
        case "$interpreter" in
            */bash) shell="bash" ;;
            *) shell="sh" ;;
        esac

        if ! have "$shell"; then
            fail "$shell is needed to check $file"
            bad=1
            continue
        fi

        if ! "$shell" -n "$file" 2>/dev/null; then
            printf '  FAIL %s has a syntax error\n' "$file" >&2
            "$shell" -n "$file" >&2 || true
            bad=1
        fi
    done

    [ "$bad" -eq 0 ] && pass "every tracked shell script parses"
    return 0
}

# --- formatting ------------------------------------------------------------

check_shfmt() {
    need shfmt "formatting" || return 0

    # Only tracked files are checked: a stray scratch script in the working
    # tree is not this repository's problem, and CI has nothing else anyway.
    # -l lists files whose formatting differs; -i 4 -ci match this repository's
    # style (four spaces, indented case branches).
    files=$(shell_files)

    # Without an explicit file list shfmt reads stdin and waits forever, which
    # would hang the gate in any tree with no tracked scripts (an exported
    # tarball, for example). Skip explicitly rather than block.
    if [ -z "$files" ]; then
        pass "shfmt: no shell scripts to check"
        return 0
    fi

    # shellcheck disable=SC2086  # one tracked path per word is intended
    unformatted=$(shfmt -i 4 -ci -l $files 2>/dev/null) || {
        fail "shfmt failed to run"
        return 0
    }

    if [ -z "$unformatted" ]; then
        pass "shfmt: formatting matches"
    else
        printf '  FAIL shfmt: these files need formatting (shfmt -w -i 4 -ci):\n' >&2
        printf '%s\n' "$unformatted" | sed 's/^/         /' >&2
        failures=$((failures + 1))
    fi
}

# --- shellcheck ------------------------------------------------------------

check_shellcheck() {
    need shellcheck "linting" || return 0

    files=$(shell_files)

    # Same as above: no arguments would make shellcheck read stdin and block.
    if [ -z "$files" ]; then
        pass "shellcheck: no shell scripts to check"
        return 0
    fi

    # shellcheck disable=SC2086  # the file list is one path per word on purpose
    if shellcheck --severity=warning --external-sources $files; then
        pass "shellcheck: no warnings"
    else
        fail "shellcheck reported problems"
    fi
}

# --- workflows -------------------------------------------------------------

check_actionlint() {
    [ -d .github/workflows ] || return 0
    need actionlint "workflow linting" || return 0

    # actionlint's -color flag is boolean-style (enable only), so colour stays
    # off by default and never needs to be passed as a value.
    if actionlint 2>&1; then
        pass "actionlint: workflows are valid"
    else
        fail "actionlint reported problems"
    fi
}

# --- Dockerfile ------------------------------------------------------------

check_hadolint() {
    [ -f Dockerfile ] || return 0
    need hadolint "Dockerfile linting" || return 0

    # --failure-threshold warning: info-level advice (DL3009, DL3059) stays in
    # the log without failing the gate, since neither is a correctness problem
    # and both are deliberate here. Warning and above still fail.
    if hadolint --failure-threshold warning Dockerfile; then
        pass "hadolint: Dockerfile follows the rules"
    else
        fail "hadolint reported problems"
    fi
}

# --- secrets ---------------------------------------------------------------

check_gitleaks() {
    need gitleaks "secret scanning" || return 0

    if gitleaks dir --no-banner --redact --exit-code 1 . 2>&1; then
        pass "gitleaks: no secrets found"
    else
        fail "gitleaks found a potential secret"
    fi
}

# --- release metadata ------------------------------------------------------

check_branding() {
    # GITHUB_REF_NAME is set on a tag push; locally it is unset and the tag
    # agreement check is simply skipped.
    tag=
    if [ "${GITHUB_REF_TYPE:-}" = "tag" ] && [ -n "${GITHUB_REF_NAME:-}" ]; then
        tag=$GITHUB_REF_NAME
    fi

    if [ -n "$tag" ]; then
        if sh scripts/check-branding.sh --tag "$tag"; then
            pass "branding and tag agree"
        else
            fail "branding checks failed"
        fi
    else
        if sh scripts/check-branding.sh; then
            pass "branding is self-consistent"
        else
            fail "branding checks failed"
        fi
    fi
}

# --- unit tests ------------------------------------------------------------

check_unit_tests() {
    [ -f tests/run.sh ] || return 0

    if sh tests/run.sh; then
        pass "scripts unit tests pass"
    else
        fail "scripts unit tests failed"
    fi
}

# --- Developer Certificate of Origin ---------------------------------------

# Only meaningful for a change under review, which is the only situation where
# "the commits this adds" is a well-defined set. A plain local run has no base
# to compare against, so the check is opt-in rather than part of every gate run:
# failing a maintainer's working tree for a missing trailer on `main` history
# would be noise. `scripts/check-dco.sh` can always be run directly.
check_dco() {
    [ "${DCO_RANGE:-}" != "" ] || return 0

    if sh scripts/check-dco.sh "$DCO_RANGE"; then
        pass "commits in $DCO_RANGE are signed off"
    else
        fail "DCO: some commits in $DCO_RANGE are not signed off"
    fi
}

# --- main ------------------------------------------------------------------

info "Running the repository gate in $root"
[ "$strict" -eq 1 ] && info "Strict mode: a missing tool is a failure"

check_shell_syntax
check_shfmt
check_shellcheck
check_actionlint
check_hadolint
check_gitleaks
check_branding
check_unit_tests
check_dco

# --- summary ---------------------------------------------------------------

printf '\n'
if [ "$failures" -ne 0 ]; then
    printf 'error: %d check(s) failed (%d skipped)\n' "$failures" "$skipped" >&2
    exit 1
fi

if [ "$skipped" -ne 0 ]; then
    warn "$skipped check(s) skipped because a tool is missing; CI runs --strict"
fi

info "All gate checks passed"
