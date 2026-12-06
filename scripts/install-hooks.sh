#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only

# Point this clone's hooks at .githooks/, so the commit-msg hook that adds the
# DCO sign-off runs on every commit.
#
# Run once per clone: core.hooksPath is local repository configuration and is
# not carried by a fetch or a clone. Nothing here is required for correctness --
# CI enforces the sign-off regardless -- this only saves you from remembering
# `git commit -s`.
#
# Usage:
#   scripts/install-hooks.sh          enable the hooks
#   scripts/install-hooks.sh --off    stop using them

set -eu

. "$(dirname "$0")/lib.sh"

root=$(repo_root)
cd "$root"

git rev-parse --git-dir >/dev/null 2>&1 ||
    die "not a git checkout; nothing to install into"

case "${1:-}" in
    '') ;;
    --off)
        if git config --get core.hooksPath >/dev/null 2>&1; then
            git config --unset core.hooksPath
            info "Removed core.hooksPath; git is back to .git/hooks"
        else
            info "core.hooksPath was not set; nothing to do"
        fi
        exit 0
        ;;
    -h | --help)
        cat <<'EOF'
Usage: install-hooks.sh [--off]

  (no argument)  set core.hooksPath to .githooks
  --off          unset it, restoring git's default
EOF
        exit 0
        ;;
    *)
        die "unknown argument: $1"
        ;;
esac

[ -d .githooks ] || die ".githooks/ is missing from this tree"

# The hooks are read from the working tree, not from git, so they must be
# executable on disk; a checkout on a filesystem without the mode bit set would
# otherwise make every commit fail with a confusing "not executable" error.
for hook in .githooks/*; do
    [ -f "$hook" ] || continue
    [ -x "$hook" ] || chmod +x "$hook"
done

git config core.hooksPath .githooks

info "core.hooksPath -> .githooks"
info "Commits now get a Signed-off-by automatically; --no-verify still bypasses it"
