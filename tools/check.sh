#!/usr/bin/env bash
# What a branch needs before it becomes a pull request:
#   - feat and fix branches add an entry under ## [Unreleased] in CHANGELOG.md;
#   - swift build and swift test pass, as on CI.
#
#   tools/check.sh [--no-tests]

source "$(dirname "$0")/lib.sh"

run_tests=true
for arg in "$@"; do
  case "$arg" in
    --no-tests) run_tests=false ;;
    -h|--help) echo "usage: tools/check.sh [--no-tests]" >&2; exit 2 ;;
    *) die "unknown option $arg" ;;
  esac
done

check_changelog "$(current_branch)"

info "swift build"
swift build

if $run_tests; then
  info "swift test"
  swift test
fi

info "All checks passed"
