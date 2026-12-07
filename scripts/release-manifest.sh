#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only

# Write the checksum and manifest files that accompany a released image.
#
# Usage:
#   release-manifest.sh --version X.Y.Z --asset FILE [--asset FILE ...] \
#       [--image IMAGE_REF] [--mirror IMAGE_REF ...] [--digest sha256:...] [--dir DIR]
#
# The manifest records what was released and which image digest it came from,
# so the publish step can prove the registry tag it promotes is the bytes that
# were tested rather than a rebuild that merely carries the same tag.
#
# Mirrors are the other registries serving the same digest (currently Docker
# Hub). They are listed separately from --image so a consumer can tell where
# the canonical copy lives from where the same bytes were copied to.
#
# Writes into DIR (default: the current directory):
#   SHA256SUMS        sha256 of every asset, in sha256sum -c format
#   <name>.json       machine-readable record of the release

set -eu

. "$(dirname "$0")/lib.sh"

usage() {
    cat <<'EOF'
Usage: release-manifest.sh --version X.Y.Z --asset FILE [options]

  --version X.Y.Z     version being released (required)
  --asset FILE        asset to checksum; repeat for each file (required)
  --image IMAGE_REF   fully qualified image reference for the record
  --mirror IMAGE_REF  another registry serving the same digest; repeat as
                      needed (for example the Docker Hub copy)
  --digest DIGEST     sha256:... of the image, as pushed
  --dir DIR           output directory (default: current directory)
  --out-name NAME     base name for the manifest without extension
                      (default: zhento-docker-<version>)
EOF
}

version=
dir=.
out_name=
image=
digest=
asset_list=
mirror_list=

while [ "$#" -gt 0 ]; do
    case "$1" in
        --version)
            [ "$#" -ge 2 ] || die "--version needs a value"
            version=$2
            shift
            ;;
        --asset)
            [ "$#" -ge 2 ] || die "--asset needs a value"
            # Newline-separated, so a path with spaces stays one item.
            asset_list="$asset_list$2
"
            shift
            ;;
        --image)
            [ "$#" -ge 2 ] || die "--image needs a value"
            image=$2
            shift
            ;;
        --mirror)
            [ "$#" -ge 2 ] || die "--mirror needs a value"
            # Newline-separated for the same reason as --asset: one reference
            # may legitimately contain characters that word splitting eats.
            mirror_list="$mirror_list$2
"
            shift
            ;;
        --digest)
            [ "$#" -ge 2 ] || die "--digest needs a value"
            digest=$2
            shift
            ;;
        --dir)
            [ "$#" -ge 2 ] || die "--dir needs a value"
            dir=$2
            shift
            ;;
        --out-name)
            [ "$#" -ge 2 ] || die "--out-name needs a value"
            out_name=$2
            shift
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            usage >&2
            die "unknown option: $1"
            ;;
    esac
    shift
done

[ -n "$version" ] || die "--version is required"
[ -n "$asset_list" ] || die "at least one --asset is required"

printf '%s' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' ||
    die "version '$version' is not X.Y.Z"

[ -n "$out_name" ] || out_name="zhento-docker-$version"

mkdir -p "$dir"

# Fail before touching any output if an asset is missing, so a bad invocation
# cannot leave a SHA256SUMS that lists nothing.
printf '%s' "$asset_list" | while IFS= read -r asset; do
    [ -n "$asset" ] || continue
    [ -f "$asset" ] || {
        echo "error: asset not found: $asset" >&2
        exit 1
    }
done || exit 1

# Basenames only: the file is meant to be checked next to the assets.
sums_tmp="$dir/SHA256SUMS.tmp"
rm -f "$sums_tmp"

printf '%s' "$asset_list" | while IFS= read -r asset; do
    [ -n "$asset" ] || continue
    printf '%s  %s\n' \
        "$(sha256sum "$asset" | awk '{print $1}')" \
        "$(basename "$asset")"
done >"$sums_tmp" || {
    rm -f "$sums_tmp"
    exit 1
}

# Move it into place only once complete, so an interrupted run never leaves a
# truncated checksum list for `sha256sum -c`.
mv -f "$sums_tmp" "$dir/SHA256SUMS"

files_json=$(
    printf '%s' "$asset_list" | while IFS= read -r asset; do
        [ -n "$asset" ] || continue
        base=$(basename "$asset")
        printf '{"name":"%s","sha256":"%s","bytes":%s}\n' \
            "$base" \
            "$(grep "  $base\$" "$dir/SHA256SUMS" | awk '{print $1}')" \
            "$(wc -c <"$asset" | tr -d ' ')"
    done
)

assets_json=$(printf '%s\n' "$files_json" | sed '/^$/d' | paste -sd, -)

# Values come from the workflow rather than a user, but a quote or a backslash
# in a tag must not be able to break the document.
json_escape() {
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

commit=$(git -C "$(repo_root)" rev-parse HEAD 2>/dev/null) || commit=unknown

mirrors_json=$(
    printf '%s' "$mirror_list" | while IFS= read -r mirror; do
        [ -n "$mirror" ] || continue
        printf '"%s"\n' "$(json_escape "$mirror")"
    done | paste -sd, -
)

cat >"$dir/$out_name.json" <<EOF
{
  "schema": 1,
  "name": "zhento-docker",
  "version": "$(json_escape "$version")",
  "tag": "v$(json_escape "$version")",
  "commit": "$(json_escape "$commit")",
  "image": "$(json_escape "$image")",
  "digest": "$(json_escape "$digest")",
  "mirrors": [$mirrors_json],
  "assets": [$assets_json]
}
EOF

info "Wrote $dir/SHA256SUMS and $dir/$out_name.json"
