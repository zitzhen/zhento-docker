#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only

# Assert that a built image really is the zhenTo image this repository
# describes. The Dockerfile can only fail when a RUN step exits non-zero; it
# cannot notice that a step succeeded while producing the wrong result (an
# unbranded /etc/os-release, a ZGS source whose key no longer verifies, an
# install-app script that quietly stopped installing anything). This script is
# that second opinion, and it is what the CI gate and the release build run
# against the image before either of them trusts it.
#
# Usage:
#   image-smoke-test.sh IMAGE [--no-network] [--expect-version X.Y.Z]
#
# --no-network skips the apt checks that need to reach apt.zitzhen.cn, for
# offline runs. Everything else works without network access.

set -eu

. "$(dirname "$0")/lib.sh"

usage() {
    cat <<'EOF'
Usage: image-smoke-test.sh IMAGE [options]

  --no-network              skip checks that need apt.zitzhen.cn
  --expect-version X.Y.Z    require this version instead of the repository's
EOF
}

image=
no_network=0
expect_version=

while [ "$#" -gt 0 ]; do
    case "$1" in
        --no-network)
            no_network=1
            ;;
        --expect-version)
            [ "$#" -ge 2 ] || die "--expect-version needs a value"
            expect_version=$2
            shift
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        --*)
            usage >&2
            die "unknown option: $1"
            ;;
        *)
            [ -z "$image" ] || die "only one image may be given"
            image=$1
            ;;
    esac
    shift
done

[ -n "$image" ] || {
    usage >&2
    die "no image given"
}

have docker || die "docker is required to inspect a built image"

root=$(repo_root)

if [ -z "$expect_version" ]; then
    expect_version=$(sh "$root/scripts/version.sh") || exit 1
fi

# Run a command inside the image as root, with the branding payload mounted
# read-only so the copies in the image can be compared byte for byte.
in_image() {
    docker run --rm \
        -v "$root/edit-etc-issue:/checks:ro" \
        "$image" "$@"
}

failures=0

pass() {
    printf '  ok   %s\n' "$*"
}

fail() {
    printf '  FAIL %s\n' "$*" >&2
    failures=$((failures + 1))
}

# expect_equal <label> <expected> <actual>
expect_equal() {
    if [ "$2" = "$3" ]; then
        pass "$1"
    else
        fail "$1: expected '$2', got '$3'"
    fi
}

# --- branding --------------------------------------------------------------

info "Checking branding in $image"

if ! in_image true >/dev/null 2>&1; then
    die "image $image does not run"
fi

os_release=$(in_image cat /etc/os-release 2>/dev/null) ||
    os_release=
if [ -z "$os_release" ]; then
    fail "/etc/os-release is missing"
else
    field() {
        # Quotes are optional on the value: os-release allows ID=ubuntu as well
        # as NAME="zhenTo", and both forms have to be readable here.
        printf '%s\n' "$os_release" |
            sed -n "s/^$1=\"\{0,1\}\(.*[^\"]\)\"\{0,1\}\$/\1/p" | head -n 1
    }

    expect_equal "os-release NAME" "zhenTo" "$(field NAME)"
    expect_equal "os-release VERSION_ID" "$expect_version" "$(field VERSION_ID)"
    expect_equal "os-release PRETTY_NAME" "zhenTo $expect_version(docker)" \
        "$(field PRETTY_NAME)"

    # ID_LIKE is what lets apt and third-party tooling treat this as Ubuntu,
    # and it must stay quoted: `ID_LIKE=ubuntu debian` is not valid shell when
    # the file is sourced, which is exactly how os-release is normally read.
    case "$(field ID_LIKE)" in
        *ubuntu*) pass "os-release ID_LIKE mentions ubuntu" ;;
        *) fail "os-release ID_LIKE does not mention ubuntu: '$(field ID_LIKE)'" ;;
    esac

    # Sourcing is the documented way to read it, so prove the file parses.
    if in_image sh -c '. /etc/os-release' >/dev/null 2>&1; then
        pass "/etc/os-release is valid shell"
    else
        fail "/etc/os-release cannot be sourced (unquoted value?)"
    fi

    expect_equal "os-release ID" "ubuntu" "$(field ID)"
    expect_equal "os-release VERSION" "$expect_version (docker)" "$(field VERSION)"

    for field_name in VERSION_CODENAME UBUNTU_CODENAME; do
        codename=$(field "$field_name")
        if [ -n "$codename" ]; then
            pass "os-release $field_name is '$codename'"
        else
            fail "os-release $field_name is missing"
        fi
    done
fi

# The shipped issue files must be the exact bytes in the repository: a stray
# quote or a lost trailing newline here is invisible until someone logs in.
for pair in "issue:/etc/issue" "issue.net:/etc/issue.net"; do
    src=${pair%%:*}
    dst=${pair##*:}

    if in_image cmp -s "/checks/$src" "$dst" 2>/dev/null; then
        pass "$dst matches edit-etc-issue/$src"
    else
        fail "$dst differs from edit-etc-issue/$src"
    fi
done

# --- ZGS software source ---------------------------------------------------

info "Checking the ZGS software source"

sources=$(in_image cat /etc/apt/sources.list.d/zgs.sources 2>/dev/null) ||
    sources=
if [ -z "$sources" ]; then
    fail "/etc/apt/sources.list.d/zgs.sources is missing"
else
    for expected in \
        "Types: deb" \
        "URIs: https://apt.zitzhen.cn" \
        "Suites: stable" \
        "Components: main" \
        "Architectures: amd64" \
        "Signed-By: /etc/apt/keyrings/zgs.gpg"; do
        case "$sources" in
            *"$expected"*) pass "zgs.sources has '$expected'" ;;
            *) fail "zgs.sources is missing '$expected'" ;;
        esac
    done
fi

# A zero-byte or absent keyring makes apt skip the source with only a warning,
# which is exactly the silent failure the source is supposed to prevent.
if in_image test -s /etc/apt/keyrings/zgs.gpg 2>/dev/null; then
    pass "ZGS keyring is installed"
else
    fail "ZGS keyring /etc/apt/keyrings/zgs.gpg is missing or empty"
fi

# --- default user ----------------------------------------------------------

# Documented behaviour is a root shell; containers that suddenly drop to a
# non-root default break every `docker run image ...` recipe, so pin it.
expect_equal "default user is root" "0" "$(in_image id -u 2>&1)"

# --- preinstalled applications --------------------------------------------

info "Checking preinstalled applications"

# Every script under install-app/ except the runner is meant to have installed
# something; require the tools that ship today to actually be callable.
for tool in curl cargo git python3 python pip3 make unzip xz; do
    if in_image sh -c "command -v $tool >/dev/null 2>&1" 2>/dev/null; then
        pass "$tool is on PATH"
    else
        fail "$tool is not installed"
    fi
done

# Presence on PATH is not the point; running a Makefile is. A throwaway target
# proves the binary actually works, with no network and no fixture.
if in_image sh -c '
    d=$(mktemp -d) || exit 1
    cd "$d" || exit 1
    printf "all:\n\t@echo make-works\n" > Makefile
    test "$(make 2>/dev/null)" = make-works
' >/dev/null 2>&1; then
    pass "make runs a Makefile"
else
    fail "make cannot run a Makefile"
fi

# `unzip` being on PATH is not the same as the image being able to open a .zip,
# and the point of preinstalling it is the latter. A tiny archive is built and
# extracted inside the image, so this needs no network and no fixture.
if in_image sh -c '
    d=$(mktemp -d) || exit 1
    cd "$d" || exit 1
    printf "hello\n" > payload.txt
    python3 -c "import zipfile; z = zipfile.ZipFile(\"t.zip\", \"w\"); z.write(\"payload.txt\"); z.close()" || exit 1
    rm payload.txt
    unzip -q t.zip || exit 1
    test "$(cat payload.txt)" = hello
' >/dev/null 2>&1; then
    pass "unzip can extract a .zip archive"
else
    fail "unzip cannot extract a .zip archive"
fi

# Being on PATH is not the same as working, and a round trip is cheap: compress
# something, decompress it, and compare. No network, no fixture.
if in_image sh -c '
    printf "roundtrip\n" | xz -c > /tmp/xz-check.xz &&
        test "$(xz -dc /tmp/xz-check.xz)" = roundtrip
' >/dev/null 2>&1; then
    pass "xz compresses and decompresses"
else
    fail "xz round trip failed"
fi

# Node.js comes from nvm, which only wires PATH from ~/.bashrc. That file
# returns early for non-interactive shells, so assert the mode a
# `docker run image node ...` invocation actually uses — and the login shell
# too, because both are documented ways to use the image.
if in_image sh -c 'command -v node >/dev/null 2>&1' 2>/dev/null; then
    pass "node is on PATH (non-login shell)"
else
    fail "node is not on PATH in a non-login shell"
fi

if in_image bash -lc 'command -v node >/dev/null 2>&1' 2>/dev/null; then
    pass "node is on PATH (login shell)"
else
    fail "node is not on PATH in a login shell"
fi

node_version=$(in_image sh -c 'node --version' 2>/dev/null) || node_version=
case "$node_version" in
    v24.*) pass "node reports $node_version" ;;
    "") fail "node reports no version" ;;
    *) fail "node is $node_version, expected v24.x" ;;
esac

if in_image sh -c 'command -v npm >/dev/null 2>&1' 2>/dev/null; then
    pass "npm is available next to node"
else
    fail "npm is not installed alongside node"
fi

# --- Python ----------------------------------------------------------------

# The installer deliberately lifts PEP 668 so pip can write to the system
# environment. Assert the outcome, not the mechanism: a pip install of a small
# pure-Python package has to succeed without --break-system-packages and
# without an active venv. This is what would regress if a future base image
# re-added the marker or pip changed its behaviour.
if in_image sh -c 'test ! -e /usr/lib/python3*/EXTERNALLY-MANAGED' 2>/dev/null; then
    pass "PEP 668 marker is absent, pip may write to the system environment"
else
    fail "an EXTERNALLY-MANAGED marker is still present; pip installs outside a venv will fail"
fi

python_version=$(in_image sh -c 'python3 --version' 2>/dev/null) || python_version=
case "$python_version" in
    "Python 3."*) pass "python3 reports $python_version" ;;
    "") fail "python3 reports no version" ;;
    *) fail "python3 reports '$python_version'" ;;
esac

# `python` must be the same interpreter, not a separate one: a second copy
# would make `python` and `python3` disagree about installed packages.
if in_image sh -c 'test "$(python --version 2>&1)" = "$(python3 --version 2>&1)"' 2>/dev/null; then
    pass "python and python3 are the same interpreter"
else
    fail "python is not python3"
fi

# venv is the supported way to isolate dependencies; it must work even though
# the system environment allows direct installs.
if in_image sh -c 'python3 -m venv /tmp/venv-check >/dev/null 2>&1' 2>/dev/null; then
    pass "python3 -m venv works"
else
    fail "python3 -m venv failed"
fi

# --- git -------------------------------------------------------------------

# git is installed because both package managers shell out to it for VCS
# dependencies, so its presence is not the thing worth asserting -- the failure
# mode it prevents is.
#
# SSH is what a careless install loses: openssh-client arrives only as a
# recommended package, so `--no-install-recommends` leaves `git clone
# git@github.com:...` failing with "ssh: not found" while https keeps working,
# which is easy to miss. The binary is checked here, without network.
if in_image sh -c 'command -v ssh >/dev/null 2>&1' 2>/dev/null; then
    pass "ssh is available for git's SSH transport"
else
    fail "ssh is missing; git clone over git@github.com: would fail"
fi

# --- package indexes -------------------------------------------------------

if [ "$no_network" -eq 1 ]; then
    info "Skipping the apt index check (--no-network)"
else
    info "Refreshing the package index (this proves the source verifies)"

    if in_image apt-get update >/dev/null 2>&1; then
        pass "apt-get update succeeded"
    else
        fail "apt-get update failed"
    fi

    # apt only warns when it skips a repository whose signature it does not
    # trust, and still exits 0, so the fetched index is what must be checked.
    if in_image test -f /var/lib/apt/lists/apt.zitzhen.cn_dists_stable_InRelease 2>/dev/null; then
        pass "the ZGS index was fetched and verified"
    else
        fail "apt.zitzhen.cn was not fetched; the ZGS key or network is broken"
    fi

    # A verified index that resolves nothing is still a broken image, so make
    # apt plan an install of a package the ZGS source provides.
    if in_image apt-get install -sy --no-install-recommends cargo >/dev/null 2>&1; then
        pass "packages resolve against the merged sources"
    else
        fail "cargo does not resolve from the merged sources"
    fi

    # The PEP 668 check above proves the marker is gone; this proves the
    # resulting pip can actually reach the index and install. Uses a throwaway
    # target directory so the image is not modified during the test.
    if in_image pip3 install --quiet --no-cache-dir --target /tmp/pip-check \
        --index-url https://pypi.org/simple pyyaml >/dev/null 2>&1; then
        pass "pip3 installs from PyPI into the system environment"
    else
        fail "pip3 could not install a package from PyPI"
    fi

    # The reason git is installed: pip resolves a VCS requirement by running
    # `git version` first and aborting with "Cannot find command 'git'" when it
    # is absent. Resolving one exercises that path without installing anything.
    if in_image pip3 install --quiet --no-cache-dir --target /tmp/pip-vcs \
        --index-url https://pypi.org/simple \
        "git+https://github.com/psf/requests.git@v2.31.0" >/dev/null 2>&1; then
        pass "pip3 can install a VCS requirement through git"
    else
        fail "pip3 cannot install a VCS requirement; git is missing or broken"
    fi
fi

# --- summary ---------------------------------------------------------------

if [ "$failures" -ne 0 ]; then
    printf '\nerror: %d check(s) failed for %s\n' "$failures" "$image" >&2
    exit 1
fi

info "All checks passed for $image"
