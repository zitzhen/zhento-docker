#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only

# The Docker Hub target, defined once.
#
# The image is published to two registries, GHCR and Docker Hub, and both serve
# the same digest: the build pushes one manifest to both in a single build, and
# the promotion copies the digested GHCR manifest to both tag sets. Each run
# reads the tags back and refuses to finish unless they resolve to the digest
# the smoke test ran against. This file is the single definition of the Docker
# Hub side, so the workflows cannot disagree about the namespace or repository.
#
# Usage:
#   docker-hub.sh                      print docker.io/oliverzhen/zhento
#   docker-hub.sh --username           print the account DOCKER_KEY belongs to
#   docker-hub.sh --ref TAG            print the reference for TAG
#   docker-hub.sh --digest REF         print the sha256 digest REF resolves to
#   docker-hub.sh --same-digests A B   print the shared digest, or fail
#
# --digest and --same-digests ask a registry, so they need docker with buildx
# and jq. Everything else is pure computation and works offline.

set -eu

. "$(dirname "$0")/lib.sh"

# The account whose access token is the DOCKER_KEY repository secret. Renaming
# it means issuing a token for the new account, which is why the login in
# .github/workflows/build-image.yml reads --username rather than repeating it:
# a test in tests/run.sh keeps the two in sync.
DOCKER_HUB_USER="oliverzhen"
DOCKER_HUB_REPOSITORY="zhento"
DOCKER_HUB_ROOT="docker.io/${DOCKER_HUB_USER}/${DOCKER_HUB_REPOSITORY}"

usage() {
    cat <<'EOF'
Usage: docker-hub.sh [--username | --ref TAG | --digest REF | --same-digests REF REF]

  (no arguments)          print the Docker Hub repository
  --username              print the account the push logs in as
  --ref TAG               print the fully qualified reference for TAG
  --digest REF            print the digest REF resolves to in its registry
  --same-digests REF REF  print the shared digest, or fail if they differ
EOF
}

# A tag a registry accepts, and never something that can address another
# repository or the registry itself: no slash, no empty value.
valid_tag() {
    printf '%s' "$1" | grep -Eq '^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$'
}

# The digest a remote reference resolves to, read from the registry without
# pulling a layer. Prints nothing and fails when the reference cannot be read,
# which is how a caller distinguishes "missing" from "different".
#
# The digest is taken from the manifest JSON rather than from a template field:
# buildx's template language cannot reach `.Manifest.digest` (the value is an
# interface, and indexing it fails), while the JSON form is what the existing
# release-mirror steps already parse.
remote_digest() {
    have docker || return 1
    have jq || return 1

    manifest=$(docker buildx imagetools inspect "$1" \
        --format '{{json .Manifest}}' 2>/dev/null) || return 1
    [ -n "$manifest" ] || return 1

    digest=$(printf '%s' "$manifest" | jq -er '.digest // empty' 2>/dev/null) ||
        return 1

    case "$digest" in
        sha256:*) printf '%s\n' "$digest" ;;
        *) return 1 ;;
    esac
}

# Both consumers run in GitHub Actions, where jq is preinstalled; saying so is
# better than reporting every tag as missing.
require_remote_tools() {
    have docker || die "docker is required to read a registry digest"
    have jq || die "jq is required to parse the registry response"
}

case "${1:-}" in
    '')
        printf '%s\n' "$DOCKER_HUB_ROOT"
        ;;
    --username)
        printf '%s\n' "$DOCKER_HUB_USER"
        ;;
    --ref)
        [ "$#" -ge 2 ] || die "--ref needs a tag"
        valid_tag "$2" || die "'$2' is not a valid image tag"
        printf '%s:%s\n' "$DOCKER_HUB_ROOT" "$2"
        ;;
    --digest)
        [ "$#" -ge 2 ] || die "--digest needs an image reference"
        require_remote_tools

        digest=$(remote_digest "$2") || digest=
        [ -n "$digest" ] ||
            die "could not read the digest of '$2'; does that tag exist, and is the registry reachable?"
        printf '%s\n' "$digest"
        ;;
    --same-digests)
        [ "$#" -ge 3 ] || die "--same-digests needs two image references"
        require_remote_tools

        first=$(remote_digest "$2") || first=
        second=$(remote_digest "$3") || second=
        [ -n "$first" ] || die "could not read the digest of '$2'"
        [ -n "$second" ] || die "could not read the digest of '$3'"

        # The two registries carry copies of one manifest, so any difference is
        # a bug in the copy step or a tag that was moved after it ran.
        [ "$first" = "$second" ] ||
            die "'$2' is $first but '$3' is $second; the registries disagree"
        printf '%s\n' "$first"
        ;;
    -h | --help)
        usage
        ;;
    *)
        usage >&2
        die "unknown argument: $1"
        ;;
esac
