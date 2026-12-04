#!/usr/bin/env bash
# Helpers shared by the tools/ scripts. Sourced, not run.

set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"

# Branch prefixes, the same words as commit and PR titles ("feat: …").
TYPES="feat fix docs chore refactor test style perf"
BASE_BRANCH="main"
# Inside .git, so it can never be committed. A fine-grained token limited to
# this repository, with Contents and Pull requests set to read and write.
TOKEN_FILE="$(git rev-parse --git-common-dir)/forel_token"

die() { echo "error: $*" >&2; exit 1; }
info() { echo "==> $*"; }

is_type() { [[ " $TYPES " == *" $1 "* ]]; }

current_branch() {
  git symbolic-ref --quiet --short HEAD || die "HEAD is detached; switch to a branch first."
}

# owner/name of the origin remote, e.g. lab421/forel.
repo_slug() {
  local url
  url="$(git remote get-url origin)"
  url="${url%.git}"
  case "$url" in
    https://github.com/*) echo "${url#https://github.com/}" ;;
    git@github.com:*) echo "${url#git@github.com:}" ;;
    *) die "origin is not a GitHub remote: $url" ;;
  esac
}

fetch_base() {
  git fetch --quiet origin "$BASE_BRANCH" || die "could not fetch origin/$BASE_BRANCH."
}

is_clean() { [[ -z "$(git status --porcelain)" ]]; }

# feat and fix branches add an entry to CHANGELOG.md, and every line they add
# sits above the first released version, i.e. under [Unreleased].
check_changelog() {
  local branch="$1" type="${1%%/*}" base release_line added start count
  [[ "$type" == "feat" || "$type" == "fix" ]] || return 0
  git rev-parse --verify --quiet "origin/$BASE_BRANCH" > /dev/null || fetch_base
  # Where the branch started, so entries main gained since don't count.
  base="$(git merge-base "origin/$BASE_BRANCH" HEAD)"
  release_line="$(grep -n '^## \[[0-9]' CHANGELOG.md | head -1 | cut -d: -f1)"
  added="$(git diff -U0 "$base" -- CHANGELOG.md \
    | sed -nE 's/^@@ -[0-9,]+ \+([0-9]+)(,([0-9]+))? @@.*/\1 \3/p')"
  [[ -n "$added" ]] || die "$branch is a $type branch but CHANGELOG.md has no new entry under ## [Unreleased]."
  while read -r start count; do
    [[ "${count:-1}" -eq 0 ]] && continue
    if [[ -n "$release_line" && "$start" -ge "$release_line" ]]; then
      die "CHANGELOG.md changes line $start, under a released version. New entries go under ## [Unreleased]."
    fi
  done <<< "$added"
  info "CHANGELOG.md has an entry under [Unreleased]"
}

# Reads the token into FOREL_GH_TOKEN. It's only ever passed to git and curl
# through the environment or a file descriptor, never on a command line, so it
# doesn't show up in ps or in the shell history.
load_token() {
  [[ -f "$TOKEN_FILE" ]] || die "no token in $TOKEN_FILE (see 'Branches and pull requests' in AGENTS.md)."
  FOREL_GH_TOKEN="$(tr -d '[:space:]' < "$TOKEN_FILE")"
  [[ -n "$FOREL_GH_TOKEN" ]] || die "$TOKEN_FILE is empty."
  export FOREL_GH_TOKEN
}

# git push with the token, ignoring any other credential helper (Keychain…)
# and storing nothing.
push_with_token() {
  GIT_TERMINAL_PROMPT=0 git \
    -c credential.helper= \
    -c credential.https://github.com.helper= \
    -c 'credential.helper=!f() { test "$1" = get || return 0; echo username=x-access-token; echo "password=$FOREL_GH_TOKEN"; }; f' \
    push "$@"
}

# github_api METHOD PATH [JSON_FILE] — prints the response body, fails on
# an HTTP error with GitHub's message.
github_api() {
  local method="$1" path="$2" data="${3:-}" out status
  out="$(mktemp)"
  local args=(--silent --show-error --output "$out" --write-out '%{http_code}'
    --request "$method"
    --header "Accept: application/vnd.github+json"
    --header "X-GitHub-Api-Version: 2022-11-28"
    --config <(printf 'header = "Authorization: Bearer %s"\n' "$FOREL_GH_TOKEN"))
  [[ -n "$data" ]] && args+=(--header "Content-Type: application/json" --data-binary "@$data")
  status="$(curl "${args[@]}" "https://api.github.com$path")" || { rm -f "$out"; die "could not reach GitHub."; }
  if [[ "$status" -ge 400 ]]; then
    echo "error: GitHub answered $status to $method $path: $(jq -r '.message // .' "$out" 2>/dev/null)" >&2
    jq -r '.errors[]? | .message // .code // empty' "$out" 2>/dev/null | sed 's/^/  /' >&2
    rm -f "$out"
    exit 1
  fi
  cat "$out"
  rm -f "$out"
}
