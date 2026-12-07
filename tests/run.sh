#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only

# Unit tests for the repository scripts. Runs with nothing but a POSIX shell:
# no bats, no docker, no network. Each test builds a throwaway fixture tree and
# drives the script under test with REPO_ROOT pointed at it, which is the whole
# reason repo_root() honours that variable.
#
# Run: sh tests/run.sh          (or scripts/check.sh, which calls it)

set -eu

TESTS_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS_DIR/.." && pwd)

passed=0
failed=0

# --- harness ---------------------------------------------------------------

tmp_dirs=

cleanup() {
    for dir in $tmp_dirs; do
        rm -rf "$dir"
    done
}
trap cleanup EXIT INT TERM

# A fresh fixture directory, removed when the run ends.
fixture() {
    dir=$(mktemp -d) || return 1
    tmp_dirs="$tmp_dirs $dir"
    printf '%s\n' "$dir"
}

ok() {
    passed=$((passed + 1))
    printf '  ok   %s\n' "$*"
}

# Succeed only when the named command is on PATH. Defined here rather than
# sourced from scripts/lib.sh, so the tests never depend on the code under test.
have() {
    command -v "$1" >/dev/null 2>&1
}

not_ok() {
    failed=$((failed + 1))
    printf '  FAIL %s\n' "$*" >&2
}

# expect_success <description> <command...>
expect_success() {
    desc=$1
    shift
    if "$@" >/dev/null 2>&1; then
        ok "$desc"
    else
        not_ok "$desc (expected success)"
    fi
}

# expect_failure <description> <command...>
expect_failure() {
    desc=$1
    shift
    if "$@" >/dev/null 2>&1; then
        not_ok "$desc (expected failure, got success)"
    else
        ok "$desc"
    fi
}

# expect_output <description> <expected> <command...>
expect_output() {
    desc=$1
    expected=$2
    shift 2

    actual=$("$@" 2>/dev/null) || actual="<script failed>"
    if [ "$actual" = "$expected" ]; then
        ok "$desc"
    else
        not_ok "$desc (expected '$expected', got '$actual')"
    fi
}

# expect_contains <description> <needle> <haystack>
expect_contains() {
    desc=$1
    needle=$2
    haystack=$3

    case "$haystack" in
        *"$needle"*) ok "$desc" ;;
        *) not_ok "$desc (missing '$needle' in '$haystack')" ;;
    esac
}

# A fixture repository shaped like this one, with a given VERSION_ID.
make_repo() {
    ver=$1
    dir=$(fixture)
    mkdir -p "$dir/edit-os-release" "$dir/edit-etc-issue" "$dir/scripts"

    cat >"$dir/edit-os-release/os-release" <<EOF
PRETTY_NAME="zhenTo ${ver}(docker)"
NAME="zhenTo"
VERSION="${ver} (docker)"
VERSION_ID="${ver}"
ID=ubuntu
ID_LIKE="ubuntu debian"
VERSION_CODENAME="resolute"
UBUNTU_CODENAME="resolute"
EOF

    printf 'zhenTo(docker) \\n \\l\n' >"$dir/edit-etc-issue/issue"
    printf 'zhenTo(docker)\n' >"$dir/edit-etc-issue/issue.net"

    # The scripts are copied so they resolve lib.sh from the fixture.
    cp "$REPO/scripts/lib.sh" "$REPO/scripts/version.sh" \
        "$REPO/scripts/check-branding.sh" "$dir/scripts/"

    printf '%s\n' "$dir"
}

# --- version.sh ------------------------------------------------------------

echo "version.sh"

repo=$(make_repo 1.2.3)

expect_output "prints VERSION_ID" "1.2.3" \
    env REPO_ROOT="$repo" sh "$REPO/scripts/version.sh"
expect_output "--tag prefixes v" "v1.2.3" \
    env REPO_ROOT="$repo" sh "$REPO/scripts/version.sh" --tag
expect_success "--check-tag accepts the matching tag" \
    env REPO_ROOT="$repo" sh "$REPO/scripts/version.sh" --check-tag v1.2.3
expect_failure "--check-tag rejects a different version" \
    env REPO_ROOT="$repo" sh "$REPO/scripts/version.sh" --check-tag v1.2.4
expect_failure "--check-tag rejects a prefix-only tag" \
    env REPO_ROOT="$repo" sh "$REPO/scripts/version.sh" --check-tag v1.2
expect_failure "--check-tag rejects an empty tag" \
    env REPO_ROOT="$repo" sh "$REPO/scripts/version.sh" --check-tag ""
expect_failure "--check-tag rejects an unrelated tag" \
    env REPO_ROOT="$repo" sh "$REPO/scripts/version.sh" --check-tag latest

# A version that is not X.Y.Z has no derivable tag and must be rejected rather
# than producing "v1.2" or "v1.2.3-rc1" by accident.
repo_bad=$(make_repo "1.2")
expect_failure "rejects a version that is not X.Y.Z" \
    env REPO_ROOT="$repo_bad" sh "$REPO/scripts/version.sh"

repo_empty=$(fixture)
mkdir -p "$repo_empty/edit-os-release"
printf 'NAME="zhenTo"\n' >"$repo_empty/edit-os-release/os-release"
expect_failure "rejects an os-release without VERSION_ID" \
    env REPO_ROOT="$repo_empty" sh "$REPO/scripts/version.sh"

expect_failure "rejects a missing os-release" \
    env REPO_ROOT="$repo_empty/nope" sh "$REPO/scripts/version.sh"

# VERSION (the display string) must not be mistaken for VERSION_ID.
repo_version=$(fixture)
mkdir -p "$repo_version/edit-os-release"
cat >"$repo_version/edit-os-release/os-release" <<'EOF'
VERSION="9.9.9"
VERSION_ID="0.1.0"
EOF
expect_output "reads VERSION_ID, not VERSION" "0.1.0" \
    env REPO_ROOT="$repo_version" sh "$REPO/scripts/version.sh"

# A commented-out assignment must be ignored.
repo_comment=$(fixture)
mkdir -p "$repo_comment/edit-os-release"
cat >"$repo_comment/edit-os-release/os-release" <<'EOF'
#VERSION_ID="1.0.0"
VERSION_ID="2.0.0"
EOF
expect_output "ignores a commented VERSION_ID" "2.0.0" \
    env REPO_ROOT="$repo_comment" sh "$REPO/scripts/version.sh"

# Usage errors are failures, not silent successes.
expect_failure "rejects an unknown argument" \
    env REPO_ROOT="$repo" sh "$REPO/scripts/version.sh" --bogus
expect_success "--help exits 0" \
    env REPO_ROOT="$repo" sh "$REPO/scripts/version.sh" --help

# --- check-branding.sh -----------------------------------------------------

echo "check-branding.sh"

expect_success "accepts a consistent tree" \
    env REPO_ROOT="$repo" sh "$REPO/scripts/check-branding.sh"
expect_success "accepts a matching --tag" \
    env REPO_ROOT="$repo" sh "$REPO/scripts/check-branding.sh" --tag v1.2.3
expect_failure "rejects a mismatched --tag" \
    env REPO_ROOT="$repo" sh "$REPO/scripts/check-branding.sh" --tag v9.9.9

# PRETTY_NAME drifting from VERSION_ID is the most likely branding mistake.
repo_pretty=$(make_repo 1.2.3)
sed -i 's/^PRETTY_NAME=.*/PRETTY_NAME="zhenTo 9.9.9(docker)"/' \
    "$repo_pretty/edit-os-release/os-release"
expect_failure "rejects a PRETTY_NAME that disagrees with VERSION_ID" \
    env REPO_ROOT="$repo_pretty" sh "$REPO/scripts/check-branding.sh"

# Unquoted ID_LIKE breaks sourcing, which is how os-release is normally read.
repo_idlike=$(make_repo 1.2.3)
sed -i 's/^ID_LIKE=.*/ID_LIKE=ubuntu debian/' \
    "$repo_idlike/edit-os-release/os-release"
expect_failure "rejects an unquoted ID_LIKE" \
    env REPO_ROOT="$repo_idlike" sh "$REPO/scripts/check-branding.sh"

# Third-party installers dispatch on ID alone, so a branded ID would make the
# image unusable with them even though everything else looks correct.
repo_id=$(make_repo 1.2.3)
sed -i 's/^ID=.*/ID=zhenTo/' "$repo_id/edit-os-release/os-release"
expect_failure "rejects a branded ID that installers cannot dispatch on" \
    env REPO_ROOT="$repo_id" sh "$REPO/scripts/check-branding.sh"

repo_noid=$(make_repo 1.2.3)
sed -i '/^ID=/d' "$repo_noid/edit-os-release/os-release"
expect_failure "rejects a missing ID" \
    env REPO_ROOT="$repo_noid" sh "$REPO/scripts/check-branding.sh"

# A missing codename makes installers that build a repository URL from it fail.
repo_nocodename=$(make_repo 1.2.3)
sed -i '/^VERSION_CODENAME=/d' "$repo_nocodename/edit-os-release/os-release"
expect_failure "rejects a missing VERSION_CODENAME" \
    env REPO_ROOT="$repo_nocodename" sh "$REPO/scripts/check-branding.sh"

# CRLF in a banner file is invisible until someone logs in.
repo_crlf=$(make_repo 1.2.3)
printf 'zhenTo(docker) \\n \\l\r\n' >"$repo_crlf/edit-etc-issue/issue"
expect_failure "rejects CRLF in /etc/issue" \
    env REPO_ROOT="$repo_crlf" sh "$REPO/scripts/check-branding.sh"

repo_missing=$(make_repo 1.2.3)
rm -f "$repo_missing/edit-etc-issue/issue.net"
expect_failure "rejects a missing issue.net" \
    env REPO_ROOT="$repo_missing" sh "$REPO/scripts/check-branding.sh"

# --- release-manifest.sh ---------------------------------------------------

echo "release-manifest.sh"

assetdir=$(fixture)
printf 'image bytes\n' >"$assetdir/zhento-docker-1.2.3-amd64.tar.zst"
printf 'checksum text\n' >"$assetdir/zhento-docker-1.2.3-amd64.tar.zst.sha256"
outdir=$(fixture)

expect_success "writes a manifest and checksums" \
    sh "$REPO/scripts/release-manifest.sh" \
    --version 1.2.3 \
    --asset "$assetdir/zhento-docker-1.2.3-amd64.tar.zst" \
    --asset "$assetdir/zhento-docker-1.2.3-amd64.tar.zst.sha256" \
    --image ghcr.io/zitzhen/zhento-docker:1.2.3 \
    --digest sha256:deadbeef \
    --dir "$outdir"

if [ -f "$outdir/SHA256SUMS" ]; then
    ok "SHA256SUMS exists"
else
    not_ok "SHA256SUMS exists"
fi

# The checksums must actually verify next to the assets.
cp "$assetdir"/* "$outdir"/
if (cd "$outdir" && sha256sum -c SHA256SUMS >/dev/null 2>&1); then
    ok "sha256sum -c accepts the generated list"
else
    not_ok "sha256sum -c accepts the generated list"
fi

manifest="$outdir/zhento-docker-1.2.3.json"
if [ -f "$manifest" ]; then
    ok "manifest is named after the version"
else
    not_ok "manifest is named after the version"
fi

if have jq; then
    expect_output "manifest records the version" "1.2.3" \
        jq -r .version "$manifest"
    expect_output "manifest records the tag" "v1.2.3" \
        jq -r .tag "$manifest"
    expect_output "manifest records the digest" "sha256:deadbeef" \
        jq -r .digest "$manifest"
    expect_output "manifest lists both assets" "2" \
        jq -r '.assets | length' "$manifest"
    # A run that did not mirror anywhere must still produce a list, not a
    # missing key: a consumer reading .mirrors should not have to special-case
    # the GHCR-only case.
    expect_output "manifest has an empty mirror list by default" "[]" \
        jq -c .mirrors "$manifest"
else
    printf '  skip  jq not installed, not validating manifest JSON\n'
fi

# The Docker Hub copy is recorded as a mirror, not as the image: the manifest
# has to keep saying which registry is canonical and which one holds a copy.
mirror_dir=$(fixture)
expect_success "records a Docker Hub mirror" \
    sh "$REPO/scripts/release-manifest.sh" \
    --version 1.2.3 \
    --asset "$assetdir/zhento-docker-1.2.3-amd64.tar.zst" \
    --image ghcr.io/zitzhen/zhento-docker:1.2.3 \
    --mirror docker.io/oliverzhen/zhento:1.2.3 \
    --digest sha256:deadbeef \
    --dir "$mirror_dir"

if have jq; then
    expect_output "the mirror is listed" \
        "docker.io/oliverzhen/zhento:1.2.3" \
        jq -r '.mirrors[0]' "$mirror_dir/zhento-docker-1.2.3.json"
    expect_output "the image reference is unchanged" \
        "ghcr.io/zitzhen/zhento-docker:1.2.3" \
        jq -r .image "$mirror_dir/zhento-docker-1.2.3.json"
else
    printf '  skip  jq not installed, not validating the mirror record\n'
fi

expect_failure "requires a value for --mirror" \
    sh "$REPO/scripts/release-manifest.sh" --version 1.2.3 \
    --asset "$assetdir/zhento-docker-1.2.3-amd64.tar.zst" --mirror

# Paths with spaces must stay one asset rather than splitting into words.
spaced=$(fixture)
printf 'x\n' >"$spaced/has space.tar.zst"
spaced_out=$(fixture)
expect_success "accepts an asset path with spaces" \
    sh "$REPO/scripts/release-manifest.sh" --version 1.2.3 \
    --asset "$spaced/has space.tar.zst" --dir "$spaced_out"
if grep -q 'has space.tar.zst' "$spaced_out/SHA256SUMS" 2>/dev/null; then
    ok "records the spaced asset under its basename"
else
    not_ok "records the spaced asset under its basename"
fi

expect_failure "rejects a missing asset" \
    sh "$REPO/scripts/release-manifest.sh" --version 1.2.3 \
    --asset "$assetdir/does-not-exist.tar.zst" --dir "$(fixture)"
expect_failure "rejects a bad version" \
    sh "$REPO/scripts/release-manifest.sh" --version 1.2 \
    --asset "$assetdir/zhento-docker-1.2.3-amd64.tar.zst" --dir "$(fixture)"
expect_failure "requires --version" \
    sh "$REPO/scripts/release-manifest.sh" \
    --asset "$assetdir/zhento-docker-1.2.3-amd64.tar.zst" --dir "$(fixture)"
expect_failure "requires at least one --asset" \
    sh "$REPO/scripts/release-manifest.sh" --version 1.2.3 --dir "$(fixture)"

# A failed run must not leave a checksum file behind that looks usable.
leftover=$(fixture)
sh "$REPO/scripts/release-manifest.sh" --version 1.2.3 \
    --asset "$assetdir/missing.tar.zst" --dir "$leftover" >/dev/null 2>&1 || true
if [ -f "$leftover/SHA256SUMS" ]; then
    not_ok "a failed run leaves no SHA256SUMS"
else
    ok "a failed run leaves no SHA256SUMS"
fi

# --- docker-hub.sh ---------------------------------------------------------

echo "docker-hub.sh"

hub="$REPO/scripts/docker-hub.sh"

# The namespace is a fact about an external account, so it is asserted rather
# than derived: a typo here pushes a release to the wrong place (or, more
# likely, fails at the very end of a long build).
expect_output "names the Docker Hub repository" "docker.io/oliverzhen/zhento" \
    sh "$hub"
expect_output "reports the account behind DOCKER_KEY" "oliverzhen" \
    sh "$hub" --username

# Version and sha tags are what the workflows publish; both must resolve to the
# repository above without a stray double colon or a dropped namespace.
expect_output "builds a reference for the version tag" \
    "docker.io/oliverzhen/zhento:0.1.1" \
    sh "$hub" --ref 0.1.1
expect_output "builds a reference for the sha tag" \
    "docker.io/oliverzhen/zhento:sha-abc123" \
    sh "$hub" --ref sha-abc123

# An empty tag is what an unset workflow output expands to, and `repo:` would
# be pushed as `repo:latest`, silently publishing over a moving tag.
expect_failure "rejects an empty tag" sh "$hub" --ref ""
expect_failure "rejects a tag with a slash" sh "$hub" --ref 1.2.3/bad
expect_failure "requires a tag for --ref" sh "$hub" --ref
expect_failure "rejects an unknown option" sh "$hub" --bogus
expect_success "--help exits 0" sh "$hub" --help

# The one that keeps the workflow and the account in sync: the login must use
# the username this script reports, never a second hard-coded copy.
if grep -q 'username: ${{ steps.meta.outputs.dockerhub_username }}' \
    "$REPO/.github/workflows/build-image.yml" 2>/dev/null; then
    ok "build-image.yml logs in with the script's username"
else
    not_ok "build-image.yml hard-codes a Docker Hub username"
fi

if grep -q 'username: ${{ steps.hubdest.outputs.username }}' \
    "$REPO/.github/workflows/release-mirror.yml" 2>/dev/null; then
    ok "release-mirror.yml logs in with the script's username"
else
    not_ok "release-mirror.yml hard-codes a Docker Hub username"
fi

# Digest comparison needs a registry and a working buildx, so only argument
# handling is testable offline -- the CI gate has neither.
expect_failure "requires two references for --same-digests" \
    sh "$hub" --same-digests docker.io/oliverzhen/zhento:0.1.1

# --- image-smoke-test.sh argument handling ---------------------------------

echo "image-smoke-test.sh"

expect_failure "requires an image argument" \
    sh "$REPO/scripts/image-smoke-test.sh"
expect_failure "rejects an unknown option" \
    sh "$REPO/scripts/image-smoke-test.sh" some-image --bogus
expect_success "--help exits 0" \
    sh "$REPO/scripts/image-smoke-test.sh" --help

# --- Dockerfile contract ---------------------------------------------------

echo "Dockerfile and layout"

if [ -f "$REPO/Dockerfile" ]; then
    ok "Dockerfile exists"
else
    not_ok "Dockerfile exists"
fi

# Every script under install-app/ except run.sh is executed by the runner; a
# script without a matching entry point silently does nothing. Assert that the
# runner globs (it iterates *.sh), so a new file is picked up automatically and
# no list has to be maintained here.
runner="$REPO/install-app/run.sh"
if grep -q '\*\.sh' "$runner" 2>/dev/null; then
    ok "install-app/run.sh installs every *.sh"
else
    not_ok "install-app/run.sh installs every *.sh"
fi

# The Dockerfile must run the runner, otherwise the app scripts never execute.
if grep -q 'install-app/run.sh' "$REPO/Dockerfile" 2>/dev/null; then
    ok "Dockerfile runs the install-app runner"
else
    not_ok "Dockerfile runs the install-app runner"
fi

# --- reusable workflow permissions -----------------------------------------

echo "reusable workflow permissions"

# A called workflow may only keep or downgrade what its caller grants. When it
# declares a scope no caller grants, GitHub rejects the whole run at startup
# with `startup_failure` and no job is ever created -- the failure this test
# exists to prevent, because it looks like the change under test broke CI.
#
# The check is deliberately simple: for the reusable workflow, every scope it
# declares must also be granted by every workflow that calls it. That is the
# condition that made the run start at all.
reusable="$REPO/.github/workflows/build-image.yml"
callers=$(grep -l 'uses: \./\.github/workflows/build-image.yml' \
    "$REPO"/.github/workflows/*.yml 2>/dev/null)

if [ -n "$callers" ]; then
    ok "found callers of the reusable workflow"

    # Scopes the reusable workflow itself declares (top level and job level).
    declared=$(grep -oE '^[[:space:]]+(packages|contents|actions|checks|id-token|issues|pull-requests|statuses|attestations):[[:space:]]*(read|write)' \
        "$reusable" 2>/dev/null |
        sed -E 's/^[[:space:]]+//' | sort -u)

    if [ -z "$declared" ]; then
        ok "the reusable workflow declares no permissions of its own"
    fi

    for caller in $callers; do
        name=$(basename "$caller")
        granted=$(grep -oE '^[[:space:]]+(packages|contents|actions|checks|id-token|issues|pull-requests|statuses|attestations):[[:space:]]*(read|write)' \
            "$caller" 2>/dev/null |
            sed -E 's/^[[:space:]]+//' | sort -u)

        # Every scope declared by the called workflow must appear in the caller.
        missing=$(printf '%s\n' "$declared" | while IFS= read -r scope; do
            [ -n "$scope" ] || continue
            printf '%s\n' "$granted" | grep -qxF "$scope" || printf '%s\n' "$scope"
        done)

        if [ -z "$missing" ]; then
            ok "$name grants every scope build-image.yml declares"
        else
            not_ok "$name does not grant $(printf '%s' "$missing" | tr '\n' ' ')(the called workflow would fail at startup)"
        fi
    done
else
    not_ok "no caller of build-image.yml was found"
fi

# --- check-dco.sh ----------------------------------------------------------

echo "check-dco.sh"

# A throwaway repository, because this check reads commit history: the fixture
# has to own its own commits rather than borrow the repository's.
#
# Identity is pinned locally so the test does not depend on the machine having
# a git user configured, and committer and author are forced to agree so a
# global setting cannot make the "matches the author" rule untestable.
dco_repo=$(fixture)
(
    cd "$dco_repo" || exit 1
    git init -q .
    git config user.name "DCO Tester"
    git config user.email "dco@example.com"
    git config commit.gpgsign false
) || not_ok "could not create the DCO fixture repository"

# commit <message>: an empty commit as DCO Tester.
dco_commit() {
    (
        cd "$dco_repo" || exit 1
        GIT_AUTHOR_NAME="DCO Tester" GIT_AUTHOR_EMAIL="dco@example.com" \
            GIT_COMMITTER_NAME="DCO Tester" GIT_COMMITTER_EMAIL="dco@example.com" \
            git commit -q --allow-empty "$@"
    )
}

# The point of using git's trailer parser rather than grepping the message: a
# line that merely mentions the tag in prose is not a signature.
dco_commit -m "base commit"

# Each case inspects only the commit it just created. Checking the whole range
# would re-report the intentionally unsigned commits from the cases before it.
dco_commit -s -m "properly signed"
expect_success "accepts a commit with a matching Signed-off-by" \
    env REPO_ROOT="$dco_repo" sh "$REPO/scripts/check-dco.sh" "HEAD^..HEAD"

dco_commit -m "not signed at all"
expect_failure "rejects a commit with no Signed-off-by" \
    env REPO_ROOT="$dco_repo" sh "$REPO/scripts/check-dco.sh" "HEAD^..HEAD"

# A prose mention must not be accepted, or the check is trivially bypassed.
dco_commit -m "$(printf 'prose mention\n\nI forgot the Signed-off-by: DCO Tester <dco@example.com> trailer.')"
expect_failure "rejects a Signed-off-by that is not in the trailer block" \
    env REPO_ROOT="$dco_repo" sh "$REPO/scripts/check-dco.sh" "HEAD^..HEAD"

dco_commit -m "$(printf 'someone else signed it\n\nSigned-off-by: Other Person <other@example.com>')"
expect_failure "rejects a Signed-off-by that does not match the author" \
    env REPO_ROOT="$dco_repo" sh "$REPO/scripts/check-dco.sh" "HEAD^..HEAD"

# Several trailers are legal and any one matching is enough; this is what a
# rebase over a branch with a co-author produces.
dco_commit -m "$(printf 'co-authored\n\nSigned-off-by: Other Person <other@example.com>\nSigned-off-by: DCO Tester <dco@example.com>')"
expect_success "accepts a matching trailer among several" \
    env REPO_ROOT="$dco_repo" sh "$REPO/scripts/check-dco.sh" "HEAD^..HEAD"

expect_success "--help exits 0" \
    env REPO_ROOT="$dco_repo" sh "$REPO/scripts/check-dco.sh" --help

expect_failure "rejects an unknown option" \
    env REPO_ROOT="$dco_repo" sh "$REPO/scripts/check-dco.sh" --bogus

expect_failure "rejects a range that cannot be resolved" \
    env REPO_ROOT="$dco_repo" sh "$REPO/scripts/check-dco.sh" no-such-rev..HEAD

# An empty range is a pass, not an error: a branch with no commits of its own
# has nothing to sign off.
expect_success "an empty range passes" \
    env REPO_ROOT="$dco_repo" sh "$REPO/scripts/check-dco.sh" "HEAD..HEAD"

# The gate only runs the DCO check when DCO_RANGE is set, so a plain local run
# is not failed by history that predates the policy. Reading the source is
# enough here: running the whole gate twice to observe one line would dominate
# the test suite's runtime.
if grep -q '\[ "${DCO_RANGE:-}" != "" \] || return 0' "$REPO/scripts/check.sh"; then
    ok "the gate skips the DCO check unless DCO_RANGE is set"
else
    not_ok "the gate does not gate the DCO check on DCO_RANGE"
fi

# --- merging must not publish ----------------------------------------------

echo "publishing is not triggered by a merge"

# The whole point of the split: CIBuild pushes an image and creates a release,
# so it must never run because something landed on main. It ran that way once
# and left :<VERSION_ID> pointing at nine different images.
cibuild="$REPO/.github/workflows/cibuild.yml"

if grep -qE '^  push:' "$cibuild" 2>/dev/null &&
    grep -qE '^      - main$' "$cibuild" 2>/dev/null; then
    not_ok "cibuild.yml still triggers on a branch push"
else
    ok "cibuild.yml does not trigger on a branch push"
fi

# ci.yml has to cover main, otherwise a merge is validated only by the pull
# request that preceded it.
if grep -qE '^  push:' "$REPO/.github/workflows/ci.yml" 2>/dev/null &&
    grep -qE '^      - main$' "$REPO/.github/workflows/ci.yml" 2>/dev/null; then
    ok "ci.yml verifies a push to main"
else
    not_ok "ci.yml does not run on a push to main; merges would go unverified"
fi

# The DCO job cannot run on a push: a squash merge rewrites the commit under
# GitHub's identity, so every merge would be reported as unsigned.
if grep -qF "if: github.event_name == 'pull_request'" "$REPO/.github/workflows/ci.yml" 2>/dev/null; then
    ok "the DCO job is limited to pull requests"
else
    not_ok "the DCO job is not limited to pull requests"
fi

# --- publishing to both registries ----------------------------------------

echo "GHCR and Docker Hub publish the same bytes"

build_wf="$REPO/.github/workflows/build-image.yml"
cibuild_wf="$REPO/.github/workflows/cibuild.yml"
mirror_wf="$REPO/.github/workflows/release-mirror.yml"

# One build, two destinations. A second build for Docker Hub would produce a
# different config digest and break the promise that both registries serve the
# same image, so the Docker Hub tags have to be in the same push.
#
# The tag list is assembled in the meta step, because an empty output inside
# the action's `tags:` block becomes `:sha-...`, an invalid reference. Check
# both halves: the Docker Hub tags exist, and one push action carries them.
if grep -qF 'dockerhub_reference}:${DIGEST}' "$build_wf" 2>/dev/null ||
    grep -qF 'dockerhub_reference}:${version}' "$build_wf" 2>/dev/null; then
    if grep -qF 'tags: ${{ steps.meta.outputs.tags }}' "$build_wf" 2>/dev/null &&
        [ "$(grep -c 'uses: docker/build-push-action' "$build_wf")" -eq 1 ]; then
        ok "build-image.yml names both registries in one push"
    else
        not_ok "build-image.yml does not push both registries from one build"
    fi
else
    not_ok "build-image.yml never mentions the Docker Hub tags"
fi

# The digest is the release identity; publishing to Docker Hub without reading
# the tags back would let a failed mirror look like a success.
if grep -qF 'Prove Docker Hub serves the same bytes' "$build_wf" 2>/dev/null; then
    ok "build-image.yml verifies the Docker Hub digest"
else
    not_ok "build-image.yml does not verify the Docker Hub digest"
fi

# The reusable workflow can only receive a secret that is declared, and only
# receives it if the caller passes it.
if grep -qE '^ +DOCKER_KEY:$' "$build_wf" 2>/dev/null; then
    ok "build-image.yml declares the DOCKER_KEY secret"
else
    not_ok "build-image.yml does not declare DOCKER_KEY"
fi

if grep -qE '^ +DOCKER_KEY: \$\{\{ secrets\.DOCKER_KEY \}\}$' "$cibuild_wf" 2>/dev/null; then
    ok "cibuild.yml passes DOCKER_KEY to the build"
else
    not_ok "cibuild.yml does not pass DOCKER_KEY; Docker Hub would never be pushed"
fi

# A release event can read secrets but a fork's pull request cannot; the mirror
# workflow must therefore degrade to GHCR-only instead of failing or, worse,
# silently doing nothing.
if grep -qF 'Docker Hub was **not** updated' "$mirror_wf" 2>/dev/null; then
    ok "release-mirror.yml warns when DOCKER_KEY is absent"
else
    not_ok "release-mirror.yml is silent about a missing DOCKER_KEY"
fi

# Both registries are read back against the released digest, which is what
# makes "mirrored" a claim about bytes rather than about a command exiting 0.
if grep -qF 'check "$DOCKERHUB_REFERENCE" "$tag"' "$mirror_wf" 2>/dev/null; then
    ok "release-mirror.yml verifies the Docker Hub tags"
else
    not_ok "release-mirror.yml does not verify the Docker Hub tags"
fi

# The release assets must record the mirror alongside the canonical image so a
# consumer can find both without reading the workflow.
if grep -qF -- '--mirror' "$cibuild_wf" 2>/dev/null; then
    ok "cibuild.yml records the Docker Hub mirror in the manifest"
else
    not_ok "cibuild.yml does not record the Docker Hub mirror"
fi

# --- commit-msg hook -------------------------------------------------------

echo "commit-msg hook"

hook="$REPO/.githooks/commit-msg"

if [ -f "$hook" ]; then
    ok "the commit-msg hook is present"
else
    not_ok "the commit-msg hook is missing"
fi

if [ -x "$hook" ]; then
    ok "the commit-msg hook is executable"
else
    not_ok "the commit-msg hook is not executable"
fi

# The hook is useless if nothing points git at it; the installer is the one
# documented way to enable it.
if [ -f "$REPO/scripts/install-hooks.sh" ]; then
    ok "an installer exists for the hooks"
else
    not_ok "scripts/install-hooks.sh is missing"
fi

# Behaviour, in a throwaway repository with its own identity and no signing.
hook_repo=$(fixture)
(
    cd "$hook_repo" || exit 1
    git init -q .
    git config user.name "Hook Tester"
    git config user.email "hook@example.com"
    git config commit.gpgsign false
    cp -r "$REPO/.githooks" .
    git config core.hooksPath .githooks
) >/dev/null 2>&1 || not_ok "could not create the hook fixture repository"

expect_success "the hook adds a sign-off to a plain commit" \
    sh -c "cd '$hook_repo' && git commit -q --allow-empty -m plain && \
        git log -1 --format='%(trailers:key=Signed-off-by,valueonly)' | \
        grep -q 'Hook Tester <hook@example.com>'"

# A second commit must not accumulate duplicates.
expect_success "the hook does not duplicate an existing sign-off" \
    sh -c "cd '$hook_repo' && git commit -q --allow-empty -s -m signed && \
        test \"\$(git log -1 --format='%(trailers:key=Signed-off-by,valueonly)' | grep -c .)\" -eq 1"

# The case the hook exists to refuse: a sign-off naming someone else.
expect_failure "the hook rejects a sign-off that does not match the author" \
    sh -c "cd '$hook_repo' && git commit -q --allow-empty -m 'wrong signer

Signed-off-by: Someone Else <other@example.com>'"

if [ "$(cd "$hook_repo" && git log -1 --format='%s')" = "signed" ]; then
    ok "the rejected commit was not created"
else
    not_ok "the rejected commit was created anyway"
fi

# The whole point: what the hook writes has to satisfy the CI check, or local
# commits would pass and then fail in CI.
if [ -n "$(cd "$hook_repo" && git rev-list --no-merges HEAD)" ]; then
    expect_success "commits produced through the hook pass check-dco.sh" \
        env REPO_ROOT="$hook_repo" sh "$REPO/scripts/check-dco.sh" \
        "$(cd "$hook_repo" && git rev-list --max-parents=0 HEAD)..HEAD"
fi

# --- summary ---------------------------------------------------------------

printf '\n%d passed, %d failed\n' "$passed" "$failed"

[ "$failed" -eq 0 ] || exit 1
