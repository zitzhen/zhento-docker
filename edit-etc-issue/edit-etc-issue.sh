#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# App-Maintainer: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only

# Switch to script dir, so the relative issue/issue.net paths always work
# no matter what the caller's cwd is (Docker RUN defaults to /).
cd "$(dirname "$0")" || exit 1

# check users
if [ "$(id -u)" -ne 0 ]; then
    echo "No root! exit!" >&2
    exit 1
fi

# install_file <source> <target>: copy one payload to its /etc path.
# /etc/issue and /etc/issue.net can be symlinks or missing in some images,
# so follow an existing symlink and create the file when it is absent.
install_file() {
    src=$1
    dst=$2

    if [ ! -f "$src" ]; then
        echo "$src not found, exiting" >&2
        return 1
    fi

    # follow the symlink: write to the real file the target points to
    if [ -L "$dst" ]; then
        # a dangling link makes readlink -f fail; cp still follows the link and
        # creates the final file, so fall back to copying through $dst directly.
        target=$(readlink -f "$dst") || {
            echo "warn: $dst is a dangling symlink, writing through it" >&2
            target=$dst
        }
    else
        target=$dst
    fi

    cp -f "$src" "$target" || {
        echo "copy fail error! ($src -> $target)" >&2
        return 1
    }

    echo "==> Installed $src -> $target"
}

install_file issue /etc/issue || exit 1
install_file issue.net /etc/issue.net || exit 1

echo "Done! Edit issue and issue.net OK!"
