#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only

set -eu

# Absolute path of the directory holding this script, so the glob below works
# no matter what the caller's cwd is (Docker RUN defaults to /).
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
# This script's own path, used to skip itself when looping over *.sh.
SELF_PATH="$SELF_DIR/$(basename "$0")"

install_apps() {
    app=
    found=0

    echo "==> Installing preinstalled applications..."

    for app in "$SELF_DIR"/*.sh; do
        [ -e "$app" ] || continue
        # Never re-run this runner itself (matched by real path, not by name,
        # so renaming or invoking through a symlink is still safe).
        if [ "$app" = "$SELF_PATH" ]; then
            continue
        fi

        found=1
        echo "==> Running ${app}"
        bash "$app"
    done

    [ "$found" -eq 1 ] || echo "==> No scripts under install-app/"
    echo "==> All applications installed."
}

install_apps
