#!/usr/bin/env bash
# Offline unit tests for scripts/check-conventional-commits.sh.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECKER="${SCRIPT_DIR}/check-conventional-commits.sh"

tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT

expect_pass() {
  if ! bash "$CHECKER" "$@" >/dev/null 2>&1; then
    printf 'FAIL: expected pass for args: %s\n' "$*" >&2
    exit 1
  fi
}

expect_exit() {
  local expected="$1"
  shift
  local rc=0
  set +e
  bash "$CHECKER" "$@" >/dev/null 2>&1
  rc=$?
  set -e
  if [[ "$rc" -ne "$expected" ]]; then
    printf 'FAIL: expected exit %s (got %s) for args: %s\n' "$expected" "$rc" "$*" >&2
    exit 1
  fi
}

# Valid Conventional Commits & PR titles (including standard technical acronyms and GitHub #N refs).
expect_pass --pr-title "ci(workflows): add shared Claude PR review workflow"
expect_pass --pr-title "feat!: require SHA-256 pin and UTF-8 encoding (#12)"
expect_pass --commit-message "fix(rollout): handle empty repositories"
expect_pass --commit-message "Merge pull request #1 from ElyxorCorp/ci/shared-claude-pr-review"

# Commit file with git comments stripped.
cat >"${tmpdir}/COMMIT_EDITMSG" <<'EOF'
docs(readme): document local commit hook

Closes #1
# Please enter the commit message for your changes.
# External tracker examples in comments like PROJ-123 are ignored by git.
EOF
expect_pass --commit-file "${tmpdir}/COMMIT_EDITMSG"

# Invalid Conventional Commit formats must exit 1.
expect_exit 1 --pr-title "Add shared workflow"
expect_exit 1 --pr-title "Merge pull request #1 from branch"
expect_exit 1 --pr-title "Unknown(scope): bad type"
expect_exit 1 --commit-message "feat(UPPER): uppercase scope not allowed"
expect_exit 1 --commit-message "fix:missing space after colon"

# External/Jira-style tracker keys in subject or body must exit 1.
expect_exit 1 --pr-title "ci(workflows): [PROJ-1059] add shared workflow"
expect_exit 1 --commit-message $'ci: add workflow\n\nRefs TEAM-42'

# Unknown flags must exit 2.
expect_exit 2 --bogus "ci: test"

echo "PASS: all check-conventional-commits tests passed"
