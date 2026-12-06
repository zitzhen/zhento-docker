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

# check
node --version
npm --version
