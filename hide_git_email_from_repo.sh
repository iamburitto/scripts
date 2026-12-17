#!/usr/bin/env bash
set -euo pipefail

die() {
    printf '%s\n' "$*" >&2
    exit 1
}

usage() {
    cat <<'HELP'
Usage: bash rewrite-git-email.sh OLD_EMAIL [OLD_EMAIL ...]
       bash rewrite-git-email.sh --help

Run from inside a Git repository with a clean working tree and a branch
that tracks a remote. Requires Git and git-filter-repo.

Set the replacement address first, for example:
    git config --local user.email 'YOUR_GITHUB_NOREPLY_ADDRESS'

Then pass one or more old addresses:
    bash /path/to/rewrite-git-email.sh 'old@example.com' 'other@example.com'

Replaces matching author and committer emails throughout the checked-out
branch. It keeps commit messages and file contents, but changes commit IDs.
The script asks before rewriting, saves a local backup branch, and verifies
the result. The backup still contains the original email addresses.

Review the rewritten history, then use the printed force-with-lease command
if you want to replace the remote branch. Other branches, tags, and clones
can still contain the original history.
HELP
}

case "${1-}" in
    -h|--help) usage; exit 0 ;;
    '') usage >&2; exit 1 ;;
esac

[[ -t 0 ]] || die "Run this script in an interactive terminal."
git filter-repo --version >/dev/null || die "Install git-filter-repo first."
branch=$(git symbolic-ref --quiet --short HEAD) || die "Check out a branch first."
[[ -z $(git status --porcelain) ]] || die "Commit or stash your changes first."
ref="refs/heads/$branch"
remote=$(git config --get "branch.$branch.remote") || die "Set an upstream first."
remote_ref=$(git config --get "branch.$branch.merge") || die "Set an upstream first."
[[ $remote != . && $remote_ref == refs/heads/* ]] || die "Use a remote branch as upstream."

# Record the remote tip for the force-push lease and check for missing commits.
git fetch "$remote" "$remote_ref"
remote_tip=$(git rev-parse FETCH_HEAD)
git merge-base --is-ancestor "$remote_tip" HEAD ||
    die "Your upstream has commits missing locally. Sync your branch first."

new_email=$(git config --get user.email) || die "Set Git user.email first."
[[ $new_email =~ ^[^[:space:]\<\>]+@[^[:space:]\<\>]+$ ]] || die "Invalid Git user.email."
# Build a temporary mailmap using only old addresses found on this branch.
mailmap=$(mktemp)
trap 'rm -f -- "$mailmap"' EXIT
emails=$(git log "$ref" --format='%ae%n%ce')
for old_email in "$@"; do
    [[ $old_email =~ ^[^[:space:]\<\>]+@[^[:space:]\<\>]+$ ]] || die "Invalid old email."
    [[ ${old_email,,} != ${new_email,,} ]] || die "Old and new emails must differ."
    if grep -Fqix -- "$old_email" <<< "$emails"; then
        printf '<%s> <%s>\n' "$new_email" "$old_email" >> "$mailmap"
    fi
done
[[ -s $mailmap ]] || die "No matching emails on $branch."

printf 'Rewrite %s in %s using %s? This changes commit IDs. [y/N] ' \
    "$branch" "$(git rev-parse --show-toplevel)" "$new_email"
read -r answer
[[ $answer == y || $answer == Y ]] || exit 0

# Keep the original branch tip for recovery and comparison.
backup="backup/before-email-rewrite-$(date -u +%Y%m%dT%H%M%SZ)"
git branch "$backup"
printf 'Local backup: %s\n' "$backup"
git filter-repo --force --refs "$ref" --mailmap "$mailmap" --preserve-commit-hashes
# Verify that the branch still has the same files and no matching old emails.
git diff --exit-code "$backup" "$ref" --
emails=$(git log "$ref" --format='%ae%n%ce')
for old_email in "$@"; do
    if grep -Fqix -- "$old_email" <<< "$emails"; then
        die "An old email remains. Review the rewrite before pushing."
    fi
done

printf '\nTo publish after reviewing the rewritten history:\n'
printf 'git push %q %q %q\n' \
    "--force-with-lease=$remote_ref:$remote_tip" "$remote" "$ref:$remote_ref"
