#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# App-Maintainer: Oliver Lin <oliver@liuxiaozhen.dev>
# App-URL: https://infozip.sourceforge.net/UnZip.html
# OS-repository: https://github.com/madler/unzip
# SPDX-License-Identifier: AGPL-3.0-only

set -e

# Refresh the index so this script also works when run on its own.
apt-get update

# unzip has no dependencies of its own, so there is nothing for the recommends
# to add and --no-install-recommends changes nothing here (verified: both forms
# install exactly one package). Written out anyway to match the other installers.
#
# Why it is preinstalled at all: zip archives are everywhere and nothing in the
# base image can open one. tar and xz cover the tar family, so the gap is
# specifically the .zip format -- `python3 -m zipfile -e` technically works but
# is not what anyone reaches for.
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends unzip

# check
unzip -v | head -n 1
