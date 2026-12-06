#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# App-Maintainer: Oliver Lin <oliver@liuxiaozhen.dev>
# App-URL: https://www.gnu.org/software/make/
# OS-repository: https://git.savannah.gnu.org/cgit/make.git
# SPDX-License-Identifier: AGPL-3.0-only

set -e

# Refresh the index so this script also works when run on its own.
apt-get update

# Same situation as xz.sh: make is already present, but only because python.sh
# keeps apt's recommended packages and python3-pip recommends build-essential.
# That is an accident of another installer's configuration, so the dependency is
# declared here instead of being inherited.
#
# What it is for: build systems that drive compilation through a Makefile rather
# than invoking the compiler directly. Modern Python and Node tooling often does
# not need it (verified: a forced --no-binary source build of MarkupSafe
# succeeds without make), so this is defence for the packages that do, not a
# prerequisite of the image's own toolchain.
#
# Single package, no dependencies of its own.
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends make

# check
make --version | head -n 1
