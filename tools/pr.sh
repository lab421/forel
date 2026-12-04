#!/usr/bin/env bash
# Pushes the current branch and opens its pull request against main. Once it's
# open, run it again to push new commits; a title or --body-file then
# replaces the pull request's own.
#
#   tools/pr.sh ["<title>"] [--body-file <file>] [--draft] [--dry-run]
#
#   tools/pr.sh "feat: Run rules on files that arrived while Forel wasn't running" --body-file /tmp/pr.md
#   tools/pr.sh            # later: push the new commits, keep title and description
#
# The title follows the commit titles: "<type>: <Sentence>", with the branch's
# type; a new pull request needs one. Without --body-file, a new pull request
# gets the template in .github/pull_request_template.md.
# feat and fix branches need a CHANGELOG.md entry under [Unreleased]. It
# doesn't build or test: tools/check.sh does, when you want it. --dry-run
# shows what it would do and stops before pushing or calling GitHub.
#
# Needs the token in .git/forel_token. Never pushes main.

source "$(dirname "$0")/lib.sh"

usage() { echo 'usage: tools/pr.sh ["<type>: <Title>"] [--body-file <file>] [--draft] [--dry-run]' >&2; exit 2; }

title=""
body_file=""
draft=false
dry_run=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --body-file) [[ $# -ge 2 ]] || usage; body_file="$2"; shift ;;
    --draft) draft=true ;;
    --dry-run) dry_run=true ;;
    -h|--help) usage ;;
    -*) die "unknown option $1" ;;
    *) [[ -z "$title" ]] || usage; title="$1" ;;
  esac
  shift
done

branch="$(current_branch)"
type="${branch%%/*}"
[[ "$branch" != "$BASE_BRANCH" ]] || die "you're on $BASE_BRANCH. Start a branch with tools/start.sh."
[[ "$branch" == */* ]] && is_type "$type" || die "branch $branch isn't named <type>/<name>; start one with tools/start.sh."

if [[ -n "$title" ]]; then
  [[ "$title" =~ ^([a-z]+)(\([a-z0-9-]+\))?:\ [A-Z] ]] \
    || die "the title must look like \"$type: Do something\" (type, colon, space, capital letter)."
  [[ "${BASH_REMATCH[1]}" == "$type" ]] || die "the title starts with '${BASH_REMATCH[1]}:' but the branch is a $type branch."
fi

if [[ -n "$body_file" ]]; then
  [[ -f "$body_file" ]] || die "no file at $body_file."
fi

is_clean || { git status --short >&2; die "commit your changes first; the pull request only shows what's committed."; }

fetch_base
commits="$(git log --oneline "origin/$BASE_BRANCH..HEAD")"
[[ -n "$commits" ]] || die "$branch has no commits that aren't on origin/$BASE_BRANCH."

check_changelog "$branch"

slug="$(repo_slug)"
owner="${slug%%/*}"

if $dry_run; then
  info "Dry run: nothing pushed, GitHub not called"
  echo "Repository: $slug"
  echo "Branch:     $branch → $BASE_BRANCH"
  echo "Title:      ${title:-(unchanged; a new PR needs one)}"
  echo "Draft:      $draft"
  echo "Commits:"
  echo "$commits" | sed 's/^/  /'
  echo "Description:"
  if [[ -n "$body_file" ]]; then sed 's/^/  /' "$body_file"
  else echo "  (template for a new PR, unchanged for an open one)"; fi
  exit 0
fi

load_token

payload="$(mktemp)"
trap 'rm -f "$payload"' EXIT

existing="$(github_api GET "/repos/$slug/pulls?state=open&head=$owner:$branch" | jq -c '.[0] // empty')"
[[ -n "$existing" || -n "$title" ]] || die "$branch has no open pull request yet; give it a title."

info "Pushing $branch to origin"
push_with_token --set-upstream origin "$branch"

if [[ -n "$existing" ]]; then
  number="$(jq -r '.number' <<< "$existing")"
  url="$(jq -r '.html_url' <<< "$existing")"
  if [[ -n "$title" || -n "$body_file" ]]; then
    jq -n --arg title "$title" 'if $title != "" then {title: $title} else {} end' > "$payload"
    if [[ -n "$body_file" ]]; then
      jq --rawfile body "$body_file" '. + {body: $body}' "$payload" > "$payload.tmp" && mv "$payload.tmp" "$payload"
    fi
    github_api PATCH "/repos/$slug/pulls/$number" "$payload" > /dev/null
    info "Pushed and updated pull request #$number: $url"
  else
    info "Pushed to pull request #$number: $url"
  fi
else
  body_source="${body_file:-$ROOT/.github/pull_request_template.md}"
  jq -n --arg title "$title" --rawfile body "$body_source" \
    --arg head "$branch" --arg base "$BASE_BRANCH" --argjson draft "$draft" \
    '{title: $title, body: $body, head: $head, base: $base, draft: $draft}' > "$payload"
  url="$(github_api POST "/repos/$slug/pulls" "$payload" | jq -r '.html_url')"
  info "Opened pull request: $url"
fi
