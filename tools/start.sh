#!/usr/bin/env bash
# Starts a branch for a new change, from an up-to-date origin/main.
#
#   tools/start.sh <type> <name> [--carry]
#
#   tools/start.sh feat catch-up-after-downtime   → feat/catch-up-after-downtime
#
# <type> is one of the commit title prefixes (feat, fix, docs, chore,
# refactor, test, style, perf); <name> is lowercase words joined by dashes.
# Uncommitted changes stop it, unless --carry brings them onto the new branch.

source "$(dirname "$0")/lib.sh"

usage() { echo "usage: tools/start.sh <type> <name> [--carry]   (types: $TYPES)" >&2; exit 2; }

carry=false
args=()
for arg in "$@"; do
  case "$arg" in
    --carry) carry=true ;;
    -h|--help) usage ;;
    -*) die "unknown option $arg" ;;
    *) args+=("$arg") ;;
  esac
done
[[ ${#args[@]} -eq 2 ]] || usage

type="${args[0]}"
name="${args[1]}"
is_type "$type" || die "'$type' isn't a type. Use one of: $TYPES."
[[ "$name" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]] || die "'$name' must be lowercase words joined by dashes, like catch-up-after-downtime."

branch="$type/$name"
git show-ref --verify --quiet "refs/heads/$branch" && die "branch $branch already exists; switch to it with: git switch $branch"

if ! is_clean && ! $carry; then
  git status --short >&2
  die "there are uncommitted changes. Commit or stash them, or pass --carry to bring them onto $branch."
fi

info "Fetching origin/$BASE_BRANCH"
fetch_base

ahead="$(git rev-list --count "origin/$BASE_BRANCH..$BASE_BRANCH" 2>/dev/null || echo 0)"
if [[ "$ahead" -gt 0 ]]; then
  echo "note: your local $BASE_BRANCH has $ahead commit(s) that aren't on origin/$BASE_BRANCH; they won't be on $branch." >&2
fi

git switch --quiet -c "$branch" "origin/$BASE_BRANCH" \
  || die "could not create $branch from origin/$BASE_BRANCH (carried changes may clash with it)."
git branch --quiet --unset-upstream 2>/dev/null || true

info "On $branch, from origin/$BASE_BRANCH ($(git rev-parse --short HEAD))"
