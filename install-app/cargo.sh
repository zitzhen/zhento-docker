#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# App-Maintainer: Oliver Lin <oliver@liuxiaozhen.dev>
# App-URL: https://cargo.site/
# OS-repository: https://github.com/rust-lang/cargo
# SPDX-License-Identifier: AGPL-3.0-only

set -e

# Refresh the index so this script also works when run on its own.
apt-get update
apt-get install -y cargo
