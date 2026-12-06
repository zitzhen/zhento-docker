#!/bin/bash
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# App-Maintainer: Oliver Lin <oliver@liuxiaozhen.dev>
# App-URL: https://nodejs.org/
# OS-repository: https://github.com/nvm-sh/nvm
# SPDX-License-Identifier: AGPL-3.0-only

set -e

# Docker RUN starts with HOME=/root and no NVM_DIR, so pin it before anything
# below touches it: without this, "$NVM_DIR/nvm.sh" expands to "/nvm.sh" and
# the script dies before nvm is ever installed.
export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"

# nvm's installer needs curl and a CA bundle. The runner installs curl.sh first,
# but keep this so the script also works when run on its own.
if ! command -v curl >/dev/null 2>&1; then
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        curl ca-certificates
fi

# install nvm
curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh | bash

# Load nvm only now: the installer is what creates $NVM_DIR/nvm.sh.
. "$NVM_DIR/nvm.sh"

# install Node.js
nvm install 24
nvm alias default 24

# nvm only wires PATH from ~/.bashrc, and that file returns early for every
# non-interactive shell. Without the links below `docker run image node` and
# anything that execs node directly (ENTRYPOINT scripts, systemd units, ssh
# one-liners) would not find it, while an interactive shell would — the kind of
# difference that only shows up in production. Link the binaries into
# /usr/local/bin, which is on PATH for every shell and for exec form.
node_bin_dir=$(dirname "$(nvm which node)")
for tool in node npm npx corepack; do
    if [ -x "$node_bin_dir/$tool" ]; then
        ln -sf "$node_bin_dir/$tool" "/usr/local/bin/$tool"
    fi
done

# check
node --version
npm --version

# Also prove the links resolve without nvm on PATH, which is how a container
# command actually runs.
env -u NVM_DIR PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    node --version
