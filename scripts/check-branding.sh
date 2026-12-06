#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only

# Verify that the branding files in this repository are self-consistent, so a
# version bump or a stray edit cannot produce an image that lies about itself.
#
# Checked here (no Docker needed):
#   - VERSION_ID is X.Y.Z and readable by scripts/version.sh
#   - PRETTY_NAME is exactly the string derived from VERSION_ID
#   - /etc/os-release parses as shell, which is how it is normally read
#   - the shipped issue files exist, are non-empty, and are LF-terminated
#   - an explicit tag (usually $GITHUB_REF_NAME) matches vVERSION_ID
#
# Usage:
#   check-branding.sh [--tag TAG]

set -eu

. "$(dirname "$0")/lib.sh"

tag=

while [ "$#" -gt 0 ]; do
    case "$1" in
        --tag)
            [ "$#" -ge 2 ] || die "--tag needs a value"
            tag=$2
            shift
            ;;
        -h | --help)
            echo "Usage: check-branding.sh [--tag TAG]"
            exit 0
            ;;
        *)
            die "unknown argument: $1"
            ;;
    esac
    shift
done

root=$(repo_root)
os_release="$root/edit-os-release/os-release"

failures=0

pass() {
    printf '  ok   %s\n' "$*"
}

fail() {
    printf '  FAIL %s\n' "$*" >&2
    failures=$((failures + 1))
}

# --- version ---------------------------------------------------------------

version=$(sh "$root/scripts/version.sh") || exit 1
pass "VERSION_ID is $version"

# --- PRETTY_NAME must follow VERSION_ID ------------------------------------

pretty=$(sed -n 's/^PRETTY_NAME="\(.*\)"$/\1/p' "$os_release")
expected_pretty="zhenTo $version(docker)"

if [ "$pretty" = "$expected_pretty" ]; then
    pass "PRETTY_NAME is '$pretty'"
else
    fail "PRETTY_NAME is '$pretty', expected '$expected_pretty' (bump it with VERSION_ID)"
fi

# --- os-release must be valid shell ---------------------------------------

# ID_LIKE="ubuntu debian" needs its quotes: unquoted, `. /etc/os-release` runs
# `debian` as a command and every consumer that sources the file breaks.
syntax_error=$(sh -n "$os_release" 2>&1) || {
    fail "edit-os-release/os-release is not valid shell: $syntax_error"
}

# shellcheck disable=SC1090  # the path is derived from the repo root at run time
if (
    unset -v version
    . "$os_release" >/dev/null 2>&1
); then
    pass "edit-os-release/os-release can be sourced"
else
    fail "edit-os-release/os-release cannot be sourced"
fi

# --- identity fields third-party installers read ----------------------------

# Installer scripts (get.docker.com, NodeSource, rustup, ...) dispatch on $ID
# alone; none of them consult ID_LIKE. An empty or branded ID makes them report
# "unsupported distribution" and abort, so pin the value this image needs.
id_value=$(sed -n 's/^ID=\(.*\)$/\1/p' "$os_release" | tr -d '"')
if [ "$id_value" = "ubuntu" ]; then
    pass "ID is ubuntu (installers dispatch on ID, not ID_LIKE)"
else
    fail "ID is '${id_value:-<unset>}', expected 'ubuntu' (third-party installers would reject the image)"
fi

# A codename that disagrees with the FROM tag makes installers build a
# repository URL that does not exist. Both spellings are read in the wild.
for field in VERSION_CODENAME UBUNTU_CODENAME; do
    value=$(sed -n "s/^$field=\(.*\)\$/\1/p" "$os_release" | tr -d '"')

    if [ -n "$value" ]; then
        pass "$field is '$value'"
    else
        fail "$field is missing or empty; installers that need a codename cannot proceed"
    fi
done

# --- shipped files ---------------------------------------------------------

for name in issue issue.net; do
    path="$root/edit-etc-issue/$name"

    if [ ! -s "$path" ]; then
        fail "edit-etc-issue/$name is missing or empty"
        continue
    fi

    # A CRLF makes the login banner render with stray characters and a
    # trailing blank line; these files are copied verbatim into /etc.
    if grep -q "$(printf '\r')" "$path"; then
        fail "edit-etc-issue/$name contains CRLF line endings"
    else
        pass "edit-etc-issue/$name is clean"
    fi

    if [ -n "$(tail -c 1 "$path")" ]; then
        fail "edit-etc-issue/$name does not end with a newline"
    fi
done

# --- tag agreement ---------------------------------------------------------

if [ -n "$tag" ]; then
    if sh "$root/scripts/version.sh" --check-tag "$tag" >/dev/null 2>&1; then
        pass "tag $tag matches the branding"
    else
        fail "tag $tag does not match version $version (expected v$version)"
    fi
fi

# --- summary ---------------------------------------------------------------

if [ "$failures" -ne 0 ]; then
    printf '\nerror: %d branding check(s) failed\n' "$failures" >&2
    exit 1
fi

info "Branding is consistent"
