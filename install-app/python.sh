#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# App-Maintainer: Oliver Lin <oliver@liuxiaozhen.dev>
# App-URL: https://www.python.org/
# OS-repository: https://github.com/python/cpython
# SPDX-License-Identifier: AGPL-3.0-only

set -e

# Refresh the index so this script also works when run on its own.
apt-get update

# No --no-install-recommends here, unlike the other installers. For Python the
# recommends carry the -dev headers (python3-dev, libpython3-dev, zlib1g-dev
# and friends), which is what lets pip build C extensions; without them a plain
# `pip install` of a package with a C part fails at the compile step. The cost
# is manpages and sphinx docs, which is the right trade for a dev image.
DEBIAN_FRONTEND=noninteractive apt-get install -y \
    python3 \
    python3-pip \
    python3-venv \
    python-is-python3

# Ubuntu 26.04 marks its Python as externally managed (PEP 668), so pip refuses
# any install that is not inside a venv: "error: externally-managed-environment".
# That guard exists to stop pip from fighting dpkg on a real system, but this is
# a container whose whole purpose is running code the user installs, so lift it
# globally instead of asking every user to remember --break-system-packages.
#
# The mark is removed rather than bypassed per command so that pip, pip3 and
# `python -m pip` all behave the same way: the file is the single thing pip
# consults, and a pip.conf flag would not cover tools that invoke pip directly.
for marker in /usr/lib/python3*/EXTERNALLY-MANAGED; do
    [ -e "$marker" ] || continue
    echo "==> Removing $marker (PEP 668) so pip can install into the system env"
    rm -f "$marker"
done

# pip warns on every root install. The warning is correct on a workstation and
# just noise in a container that runs as root by design, and it trains people to
# ignore pip output. Record the reason in the config so nobody reintroduces it.
mkdir -p /etc/pip
cat >/etc/pip.conf <<'EOF'
[global]
# This image runs as root by design (see scripts/image-smoke-test.sh), so the
# "running pip as the 'root' user" warning would fire on every install.
root-user-action = ignore
EOF

# check
python3 --version
python --version
pip3 --version
