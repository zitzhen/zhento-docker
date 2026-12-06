#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# App-Maintainer: Oliver Lin <oliver@liuxiaozhen.dev>
# App-URL: https://git-scm.com/
# OS-repository: https://github.com/git/git
# SPDX-License-Identifier: AGPL-3.0-only

set -e

# Refresh the index so this script also works when run on its own.
apt-get update

# apt's recommended packages are kept here, unlike curl.sh and cargo.sh.
#
# For git the recommends carry openssh-client, which is what makes
# `git clone git@github.com:...` work at all: without it the clone dies with
# "ssh: not found" and the SSH form of every remote is unusable. The other
# recommends (less for the pager, ca-certificates for https) are small and are
# needed the moment git is used in earnest.
#
# Both transports matter in this image: git is here so that `pip install
# git+https://...` and `npm install <github:owner/repo>` resolve, and users just
# as often clone over SSH as over https.
DEBIAN_FRONTEND=noninteractive apt-get install -y git

# check
git --version
