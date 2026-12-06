#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only

# Single source of truth for the version of this image: VERSION_ID in
# edit-os-release/os-release, the file the image actually ships as
# /etc/os-release. The release workflow, the tag check and the asset names all
# read it from here so they cannot drift apart.
#
# Usage:
#   version.sh                 print the version (X.Y.Z)
#   version.sh --tag           print the release tag (vX.Y.Z)
#   version.sh --check-tag T   exit 0 only if T is the tag for this version
#
# Exit status is 1 with a message on stderr when the file is missing, the value
# is not X.Y.Z, or the tag does not match.

set -eu

. "$(dirname "$0")/lib.sh"

OS_RELEASE_NAME="edit-os-release/os-release"

os_release_file() {
    printf '%s\n' "$(repo_root)/$OS_RELEASE_NAME"
}

# The branded version. Deliberately strict: the tag, the asset names and the
# registry tags are all derived from it, and a value like "0.1" or "0.1.0-docker"
# would produce a tag nobody can predict.
read_version() {
    file=$(os_release_file)
    [ -f "$file" ] || die "$OS_RELEASE_NAME not found"

    # Only the assignment line is interesting; VERSION (without _ID) and any
    # commented-out line must not match.
    version=$(sed -n 's/^VERSION_ID="\(.*\)"$/\1/p' "$file")

    [ -n "$version" ] || die "no VERSION_ID=\"...\" line in $OS_RELEASE_NAME"

    printf '%s' "$version" |
        grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' ||
        die "VERSION_ID '$version' in $OS_RELEASE_NAME is not X.Y.Z, so no tag can be derived from it"

    printf '%s\n' "$version"
}

usage() {
    cat <<'EOF'
Usage: version.sh [--tag | --check-tag TAG]

  (no arguments)     print the version from edit-os-release/os-release
  --tag              print the release tag (vX.Y.Z)
  --check-tag TAG    succeed only when TAG is the tag for this version
EOF
}

main() {
    case "${1:-}" in
        '')
            read_version
            ;;
        --tag)
            printf 'v%s\n' "$(read_version)"
            ;;
        --check-tag)
            [ "$#" -eq 2 ] || die "--check-tag needs exactly one argument"
            version=$(read_version)
            expected="v$version"

            # A blank tag is what an unset workflow input expands to; reporting
            # the expected tag is far more useful than "mismatch: ''".
            [ -n "$2" ] || die "no tag given; this tree builds $expected"

            [ "$2" = "$expected" ] ||
                die "tag '$2' does not match ${OS_RELEASE_NAME} VERSION_ID '$version' (expected '$expected'); bump VERSION_ID or retag"
            ;;
        -h | --help)
            usage
            ;;
        *)
            usage >&2
            die "unknown argument: $1"
            ;;
    esac
}

main "$@"
