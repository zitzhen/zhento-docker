#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# App-Maintainer: Oliver Lin <oliver@liuxiaozhen.dev>
# App-URL: https://apt.zitzhen.cn/
# OS-repository: https://github.com/zitzhen/ZGS
# SPDX-License-Identifier: AGPL-3.0-only

# Register ZGS (ZIT General Software Source, https://apt.zitzhen.cn) as a
# default software source of this system: install the signing key bundled next
# to this script and write the deb822 source definition, so `apt` can install
# packages from ZGS without any extra setup.

set -eu

# Switch to script dir, so the bundled apt-key.asc path always works no matter
# what the caller's cwd is (Docker RUN defaults to /).
cd "$(dirname "$0")" || exit 1

# check users
if [ "$(id -u)" -ne 0 ]; then
    echo "No root! exit!" >&2
    exit 1
fi

# --- configuration ---------------------------------------------------------

# ZGS is published over HTTPS only; apt in every Debian family release in scope
# speaks https natively, so no extra transport helper (apt-transport-https) is
# needed.
ZGS_URI="https://apt.zitzhen.cn"
ZGS_SUITE="stable"
ZGS_COMPONENT="main"

# The repository currently publishes amd64 only; declaring it keeps apt from
# asking for an index that does not exist on other architectures.
ZGS_ARCH="amd64"

# Bundled signing key (exported from https://apt.zitzhen.cn/apt-key.asc) and
# where the dearmored copy is installed. A dedicated keyring keeps the key
# scoped to this source instead of trusting it for every repository.
KEY_SRC="apt-key.asc"
KEYRING_DIR="/etc/apt/keyrings"
KEYRING="$KEYRING_DIR/zgs.gpg"
SOURCES_FILE="/etc/apt/sources.list.d/zgs.sources"

# `apt-get update` runs at the end unless --no-update is passed, so the source
# is usable straight after the script returns.
do_update=1

for arg in "$@"; do
    case "$arg" in
        --no-update) do_update=0 ;;
        -h | --help)
            echo "Usage: $0 [--no-update]"
            exit 0
            ;;
        *)
            echo "Unknown argument: $arg" >&2
            echo "Usage: $0 [--no-update]" >&2
            exit 1
            ;;
    esac
done

# --- helpers ---------------------------------------------------------------

# --dearmor is the only reason GnuPG is needed, and https transport needs a CA
# bundle: the minimal Ubuntu image ships neither (only gpgv), so install
# whichever is missing in one pass. `gpg` is requested rather than the `gnupg`
# meta-package, which would also drag in dirmngr and gpgsm (~1.7MB of keyserver
# and S/MIME machinery) that dearmoring never uses.
ensure_dependencies() {
    need_gpg=0
    need_ca=0

    command -v gpg >/dev/null 2>&1 || need_gpg=1
    [ -f /etc/ssl/certs/ca-certificates.crt ] || need_ca=1

    [ "$need_gpg" -eq 1 ] || [ "$need_ca" -eq 1 ] || return 0

    packages=""
    [ "$need_gpg" -eq 1 ] && packages="gpg"
    if [ "$need_ca" -eq 1 ]; then
        packages="${packages:+$packages }ca-certificates"
    fi

    echo "==> Installing $packages (needed for the signing key and https)"
    apt-get update
    # shellcheck disable=SC2086  # word splitting of the package list is intended
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends $packages
}

# An earlier setup may have written a one-line sources file (the style the ZGS
# README documented, possibly still pointing at the deprecated
# apt-general.zitzhen.cn host). Keeping it next to zgs.sources makes apt
# complain about a duplicate source and fetch the same index twice, so retire
# it into a backup instead of deleting what we did not create.
retire_legacy_list() {
    legacy="/etc/apt/sources.list.d/zgs.list"

    [ -f "$legacy" ] || return 0

    echo "warn: $legacy duplicates this source, moving it aside" >&2
    mv -f "$legacy" "$legacy.bak" || {
        echo "could not move $legacy aside, exiting" >&2
        return 1
    }
}

install_key() {
    if [ ! -f "$KEY_SRC" ]; then
        echo "$KEY_SRC not found, exiting" >&2
        return 1
    fi

    mkdir -p "$KEYRING_DIR"

    # Import into a temporary file and move it into place, so an interrupted
    # run never leaves apt with a half-written keyring it would refuse.
    tmp="$KEYRING.tmp"
    rm -f "$tmp"

    if grep -q 'BEGIN PGP PUBLIC KEY BLOCK' "$KEY_SRC"; then
        # Isolate the GnuPG home in a temp dir: dearmoring needs no keyring,
        # and creating /root/.gnupg as a side effect would be an unwanted
        # change to the image.
        gnupg_home=$(mktemp -d) || {
            echo "mktemp fail error!" >&2
            return 1
        }
        chmod 700 "$gnupg_home"

        GNUPGHOME="$gnupg_home" gpg --batch --yes --no-tty --dearmor \
            -o "$tmp" "$KEY_SRC" || {
            echo "dearmor fail error!" >&2
            rm -f "$tmp"
            rm -rf "$gnupg_home"
            return 1
        }
        rm -rf "$gnupg_home"
    else
        # already a binary keyring: use it as is
        cp -f "$KEY_SRC" "$tmp" || {
            echo "copy fail error!" >&2
            rm -f "$tmp"
            return 1
        }
    fi

    if [ ! -s "$tmp" ]; then
        echo "empty keyring produced, exiting" >&2
        rm -f "$tmp"
        return 1
    fi

    # apt runs as _apt; the key must be world-readable.
    chmod 0644 "$tmp"
    mv -f "$tmp" "$KEYRING" || {
        echo "install keyring fail error!" >&2
        rm -f "$tmp"
        return 1
    }

    echo "==> Installed signing key -> $KEYRING"
}

write_sources() {
    sources_dir=$(dirname "$SOURCES_FILE")
    mkdir -p "$sources_dir"

    # deb822: one stanza, absolute Signed-By so apt does not have to search the
    # trusted keyrings for the right key.
    tmp="$SOURCES_FILE.tmp"
    if ! cat >"$tmp" <<EOF
# ZGS — ZIT General Software Source
# https://apt.zitzhen.cn — maintainer: ZIT Studio <https://zitzhen.cn/>
# Managed by add-zgs-source.sh; edit that script instead of this file.
Types: deb
URIs: $ZGS_URI
Suites: $ZGS_SUITE
Components: $ZGS_COMPONENT
Architectures: $ZGS_ARCH
Signed-By: $KEYRING
EOF
    then
        echo "write $SOURCES_FILE fail error!" >&2
        rm -f "$tmp"
        return 1
    fi

    chmod 0644 "$tmp"
    mv -f "$tmp" "$SOURCES_FILE" || {
        echo "install $SOURCES_FILE fail error!" >&2
        rm -f "$tmp"
        return 1
    }

    echo "==> Installed source -> $SOURCES_FILE"
}

# --- main ------------------------------------------------------------------

ensure_dependencies
retire_legacy_list || exit 1
install_key || exit 1
write_sources || exit 1

if [ "$do_update" -eq 1 ]; then
    echo "==> Refreshing the package index"
    # Capture apt's status rather than letting `set -e` abort with its bare
    # exit 100, so the failure can be explained below.
    update_status=0
    apt-get update || update_status=$?

    # Confirm the source actually signed off instead of trusting apt-get
    # update's exit status alone: apt only warns when it skips a repository
    # whose key it does not trust, and the exit status stays 0.
    list_host=$(printf '%s' "$ZGS_URI" | sed -e 's|^[a-z]*://||' -e 's|/.*$||')
    release_list="/var/lib/apt/lists/${list_host}_dists_${ZGS_SUITE}_InRelease"
    if [ ! -f "$release_list" ]; then
        echo "error: $ZGS_URI was not fetched; check the signing key and the network" >&2
        exit 1
    fi

    if [ "$update_status" -ne 0 ]; then
        echo "error: apt-get update failed (exit $update_status)" >&2
        exit "$update_status"
    fi
fi

echo "Done! ZGS added as a default software source."
