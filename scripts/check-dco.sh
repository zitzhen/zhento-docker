#!/bin/sh
# Copyright (C) 2026 ZIT STUDIO
# Author: Oliver Lin <oliver@liuxiaozhen.dev>
# SPDX-License-Identifier: AGPL-3.0-only

# Verify the Developer Certificate of Origin (DCO) on the commits a pull
# request adds.
#
# A commit is signed off when its message carries a trailer
#
#     Signed-off-by: Name <email>
#
# whose Name <email> matches the commit's author. That is all the DCO asks for:
# the trailer is the author's statement that they have the right to contribute
# the change. Git creates it with `git commit -s`.
#
# Scope is the range, not the whole history: some commits that predate this
# check carry no trailer, and rewriting published history to add one is not
# worth doing. Only what a change introduces has to be signed off.
#
# Usage:
#   check-dco.sh                 commits on HEAD not on the default branch
#   check-dco.sh BASE            commits reachable from HEAD but not from BASE
#   check-dco.sh BASE..HEAD      the same, spelled as a range
#
# Exit status is 0 when every commit in range is signed off.

set -eu

. "$(dirname "$0")/lib.sh"

usage() {
    cat <<'EOF'
Usage: check-dco.sh [BASE | BASE..HEAD]

  no argument   use the default branch as BASE (origin/main, then main)
  BASE          check commits in BASE..HEAD
  BASE..HEAD    same, spelled as a range

A commit passes when it carries

    Signed-off-by: Name <email>

matching the commit's author.
EOF
}

range=
default_branch=

while [ "$#" -gt 0 ]; do
    case "$1" in
        -h | --help)
            usage
            exit 0
            ;;
        --default-branch)
            [ "$#" -ge 2 ] || die "--default-branch needs a value"
            default_branch=$2
            shift
            ;;
        --*)
            usage >&2
            die "unknown option: $1"
            ;;
        *)
            [ -z "$range" ] || die "only one BASE or range may be given"
            range=$1
            ;;
    esac
    shift
done

root=$(repo_root)
cd "$root"

git rev-parse --git-dir >/dev/null 2>&1 ||
    die "check-dco.sh needs a git checkout (it reads commit messages)"

# Resolve BASE. The default branch name is not fixed: a local clone may only
# have `main` while CI only knows `origin/main`, so try both before giving up
# rather than failing a PR that is perfectly fine.
find_default_branch() {
    if [ -n "$default_branch" ]; then
        printf '%s\n' "$default_branch"
        return 0
    fi

    for candidate in origin/main main origin/master master; do
        if git rev-parse --verify --quiet "$candidate" >/dev/null 2>&1; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done

    return 1
}

if [ -n "$range" ]; then
    case "$range" in
        *..*) rev_range=$range ;;
        *) rev_range="$range..HEAD" ;;
    esac
else
    base=$(find_default_branch) ||
        die "no default branch found; pass BASE explicitly"
    rev_range="$base..HEAD"
fi

# A shallow clone has no history to walk; that is a setup problem, not a
# contributor's, so say so instead of reporting every commit as unsigned.
if [ "$(git rev-parse --is-shallow-repository 2>/dev/null)" = "true" ]; then
    die "shallow clone: the DCO check needs full history (fetch-depth: 0)"
fi

git rev-list --no-merges "$rev_range" >/dev/null 2>&1 ||
    die "cannot resolve range '$rev_range'"

# Merge commits are exempt. A merge introduces no new authorship, and GitHub's
# merge button does not create a sign-off either; requiring one would fail every
# PR merged with a merge commit. --no-merges drops them everywhere below.
if [ -z "$(git rev-list --no-merges "$rev_range")" ]; then
    info "No commits to check in $rev_range"
    exit 0
fi

failures=0
checked=0
sep=$(printf '\037')

# One commit per line: hash and author, separated by \x1f (which cannot occur in
# a commit message). The sign-off trailers are read per commit below, so a
# multi-line value can never split a record.
report=$(git log --no-merges --reverse \
    --format="%H${sep}%an <%ae>" "$rev_range")

tmp_signoffs=$(mktemp) || die "mktemp failed"
trap 'rm -f "$tmp_signoffs"' EXIT INT TERM

# Read the report through file descriptor 3 so the loop runs in this shell and
# can update the counters (a plain pipe would run it in a subshell).
while IFS= read -r record <&3; do
    [ -n "$record" ] || continue
    checked=$((checked + 1))

    hash=$(printf '%s' "$record" | cut -d"$sep" -f1)
    author=$(printf '%s' "$record" | cut -d"$sep" -f2)
    subject=$(git log -1 --format='%s' "$hash")

    # The sign-off list is fetched per commit with `valueonly` and no custom
    # separator, so git prints one trailer per line and a name containing a
    # comma cannot be split apart.
    signoffs=$(git log -1 --format='%(trailers:key=Signed-off-by,valueonly)' "$hash")

    if [ -z "$signoffs" ]; then
        printf '  FAIL %s  %s\n' "$hash" "$subject" >&2
        printf '         no Signed-off-by; author is %s\n' "$author" >&2
        printf '         fix with: git commit --amend -s\n' >&2
        failures=$((failures + 1))
        continue
    fi

    # Any one of the trailers may carry the author's identity, so scan them all.
    # Whitespace is squeezed on both sides: git preserves the trailer value
    # verbatim, so a stray double space should not fail a correct signature.
    matched=0
    want=$(printf '%s' "$author" | tr -s ' ')
    printf '%s\n' "$signoffs" >"$tmp_signoffs"
    while IFS= read -r signoff <&4; do
        [ -n "$signoff" ] || continue
        if [ "$(printf '%s' "$signoff" | tr -s ' ')" = "$want" ]; then
            matched=1
            break
        fi
    done 4<"$tmp_signoffs"

    if [ "$matched" -eq 1 ]; then
        printf '  ok   %s  %s\n' "$hash" "$subject"
    else
        printf '  FAIL %s  %s\n' "$hash" "$subject" >&2
        printf '         Signed-off-by does not match the author\n' >&2
        printf '         author:    %s\n' "$author" >&2
        printf '         signed by: %s\n' "$signoffs" >&2
        failures=$((failures + 1))
    fi
done 3<<EOF
$report
EOF

if [ "$failures" -ne 0 ]; then
    printf '\nerror: %d of %d commit(s) in %s are not signed off\n' \
        "$failures" "$checked" "$rev_range" >&2
    printf 'Fix the last commit with `git commit --amend -s`, earlier ones with\n' >&2
    printf '`git rebase --signoff <base>`. Pushing an amended branch needs --force-with-lease.\n' >&2
    exit 1
fi

info "All $checked commit(s) in $rev_range are signed off"
