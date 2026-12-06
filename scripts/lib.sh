#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only

# Shared helpers for the repository scripts. Sourced, never executed:
#
#     . "$(dirname "$0")/lib.sh"
#
# Nothing in here writes to the filesystem or needs root, so the scripts that
# source it stay usable from a plain checkout, from the CI gate, and from a
# maintainer's shell.

# Directory of the script that sourced this file. `$0` is still that script's
# path at this point, which is what makes the scripts work from any cwd.
_lib_script_dir=$(cd "$(dirname "$0")" && pwd)

# Print a diagnostic line and exit with the given status.
die() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}

# Print a progress line to stdout.
info() {
    printf '==> %s\n' "$*"
}

# Print a warning to stderr without exiting.
warn() {
    printf 'warn: %s\n' "$*" >&2
}

# Succeed only when the named command is on PATH.
have() {
    command -v "$1" >/dev/null 2>&1
}

# Absolute path of the repository root: the scripts all live in scripts/, one
# level below it. REPO_ROOT overrides the derived value, which is what the tests
# use to point a script at a fixture tree instead of this checkout.
repo_root() {
    if [ -n "${REPO_ROOT:-}" ]; then
        printf '%s\n' "$REPO_ROOT"
        return 0
    fi

    (cd "$_lib_script_dir/.." && pwd)
}
