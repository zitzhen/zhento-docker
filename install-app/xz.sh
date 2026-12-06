#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# App-Maintainer: Oliver Lin <oliver@liuxiaozhen.dev>
# App-URL: https://tukaani.org/xz/
# OS-repository: https://github.com/tukaani-project/xz
# SPDX-License-Identifier: AGPL-3.0-only

set -e

# Refresh the index so this script also works when run on its own.
apt-get update

# xz is here for a less obvious reason than the other installers: it already
# arrives as a side effect of python.sh keeping apt's recommended packages
# (python3-pip recommends build-essential, which pulls xz-utils in). This script
# makes that dependency explicit rather than incidental, because the incidental
# version is one refactor away from silently disappearing -- adding
# --no-install-recommends to python.sh is a reasonable-looking change that would
# take xz and make with it, and nothing would report the loss.
#
# Single package, no dependencies of its own.
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends xz-utils

# check
xz --version | head -n 1
