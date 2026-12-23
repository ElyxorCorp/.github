#!/usr/bin/env bash
# Roll out the thin Claude PR review caller workflow to ElyxorCorp repositories.
# Dry-run by default: pass --execute to create branches and draft PRs.

set -euo pipefail

readonly ORG="${CLAUDE_REVIEW_ORG:-ElyxorCorp}"
readonly SHARED_REPO=".github"
readonly BRANCH="ci/claude-review-caller"
readonly WORKFLOW_PATH=".github/workflows/claude-review.yml"
export GH_HTTP_TIMEOUT="${GH_HTTP_TIMEOUT:-30s}"

usage() {
  cat <<'EOF'
Usage: scripts/rollout-claude-review.sh [--dry-run] [--execute] [--repo <name>]...

Options:
  --dry-run        Read-only mode (default when called with no arguments).
  --execute        Create branch ci/claude-review-caller and open draft PRs.
  --repo <name>    Limit to one or more repository names in ElyxorCorp.
  -h, --help       Show this help text.
EOF
}

die_usage() {
  printf 'error: %s\n' "$1" >&2
  exit 2
}

validate_repo_name() {
  local name="$1"
  if [[ ! "$name" =~ ^[A-Za-z0-9._-]+$ ]] || [[ "$name" == "." ]] || [[ "$name" == ".." ]]; then
    die_usage "invalid repository name: $name"
  fi
}

execute=false
declare -a target_repos=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      execute=false
      shift
      ;;
    --execute)
      execute=true
      shift
      ;;
    --repo)
      [[ $# -ge 2 ]] || die_usage "--repo requires a repository name"
      validate_repo_name "$2"
      target_repos+=("$2")
      shift 2
      ;;
    --repo=*)
      val="${1#--repo=}"
      [[ -n "$val" ]] || die_usage "--repo requires a repository name"
      validate_repo_name "$val"
      target_repos+=("$val")
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die_usage "unknown argument: $1"
      ;;
  esac
done

for tool in gh jq base64; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    printf 'error: required tool not found: %s\n' "$tool" >&2
    exit 1
  fi
done

if [[ ! "$ORG" =~ ^[A-Za-z0-9-]+$ ]]; then
  printf 'error: invalid organization name: %s\n' "$ORG" >&2
  exit 1
fi

caller_workflow_content() {
  cat <<'EOF'
name: Claude PR Review

on:
  pull_request:
    types: [review_requested]

permissions: {}

jobs:
  review:
    uses: ElyxorCorp/.github/.github/workflows/claude-pr-review.yml@main
    permissions:
      contents: read
      pull-requests: read
      issues: read
      id-token: write
EOF
}

pr_title="ci(workflows): add shared Claude PR review caller"

# Keep this heredoc in a function: bash 3.2 cannot parse an unpaired quote in a
# heredoc nested directly inside $(...).
pr_body_content() {
  cat <<'EOF'
Adds `.github/workflows/claude-review.yml` to delegate `review_requested` pull request events to the organization's shared reusable workflow (`ElyxorCorp/.github/.github/workflows/claude-pr-review.yml@main`).

Before merging, confirm the Claude GitHub App has access to this repository under organization settings.
EOF
}

pr_body=$(pr_body_content)

had_failure=0

process_repo_json() {
  local repo_json="$1"
  local repo archived disabled is_fork default_branch

  repo=$(jq -r '.name' <<<"$repo_json")
  archived=$(jq -r '.archived' <<<"$repo_json")
  disabled=$(jq -r '.disabled // false' <<<"$repo_json")
  is_fork=$(jq -r '.fork' <<<"$repo_json")
  default_branch=$(jq -r '.default_branch // ""' <<<"$repo_json")

  if [[ "$repo" == "$SHARED_REPO" ]]; then
    printf 'SKIP %s (shared workflow repository)\n' "$repo"
    return 0
  fi
  if [[ "$archived" == "true" ]]; then
    printf 'SKIP %s (archived)\n' "$repo"
    return 0
  fi
  if [[ "$disabled" == "true" ]]; then
    printf 'SKIP %s (disabled)\n' "$repo"
    return 0
  fi
  if [[ "$is_fork" == "true" ]]; then
    printf 'SKIP %s (fork)\n' "$repo"
    return 0
  fi
  if [[ -z "$default_branch" ]] || [[ ! "$default_branch" =~ ^[A-Za-z0-9._/-]+$ ]] || [[ "$default_branch" == *".."* ]]; then
    printf 'SKIP %s (no valid default branch)\n' "$repo"
    return 0
  fi

  local base_ref_json base_sha err_out
  if ! base_ref_json=$(gh api "repos/${ORG}/${repo}/git/ref/heads/${default_branch}" 2>&1); then
    if grep -q "HTTP 404\|HTTP 409\|Git Repository is empty" <<<"$base_ref_json"; then
      printf 'SKIP %s (empty repository)\n' "$repo"
      return 0
    fi
    printf 'FAIL %s (unable to read default branch %s)\n' "$repo" "$default_branch"
    had_failure=1
    return 0
  fi
  base_sha=$(jq -r '.object.sha // ""' <<<"$base_ref_json")
  if [[ ! "$base_sha" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]]; then
    printf 'FAIL %s (invalid SHA on %s)\n' "$repo" "$default_branch"
    had_failure=1
    return 0
  fi

  if err_out=$(gh api "repos/${ORG}/${repo}/contents/${WORKFLOW_PATH}?ref=${default_branch}" 2>&1); then
    printf 'SKIP %s (already has %s)\n' "$repo" "$WORKFLOW_PATH"
    return 0
  elif ! grep -q "HTTP 404" <<<"$err_out"; then
    printf 'FAIL %s (unable to check %s)\n' "$repo" "$WORKFLOW_PATH"
    had_failure=1
    return 0
  fi

  if err_out=$(gh api "repos/${ORG}/${repo}/git/ref/heads/${BRANCH}" 2>&1); then
    printf 'SKIP %s (branch %s already exists)\n' "$repo" "$BRANCH"
    return 0
  elif ! grep -q "HTTP 404" <<<"$err_out"; then
    printf 'FAIL %s (unable to check branch %s)\n' "$repo" "$BRANCH"
    had_failure=1
    return 0
  fi

  local open_prs
  if ! open_prs=$(gh api "repos/${ORG}/${repo}/pulls?state=open&head=${ORG}:${BRANCH}&per_page=1" 2>&1); then
    printf 'FAIL %s (unable to check open PRs)\n' "$repo"
    had_failure=1
    return 0
  fi
  if [[ "$(jq 'length' <<<"$open_prs")" -gt 0 ]]; then
    printf 'SKIP %s (open PR for %s already exists)\n' "$repo" "$BRANCH"
    return 0
  fi

  if [[ "$execute" != "true" ]]; then
    printf 'WOULD %s (open draft PR %s -> %s)\n' "$repo" "$BRANCH" "$default_branch"
    return 0
  fi

  local ref_payload content_b64 file_payload pr_payload pr_resp pr_url
  ref_payload=$(jq -n --arg ref "refs/heads/${BRANCH}" --arg sha "$base_sha" '{ref: $ref, sha: $sha}')
  if ! gh api -X POST "repos/${ORG}/${repo}/git/refs" --input - <<<"$ref_payload" >/dev/null 2>&1; then
    printf 'FAIL %s (unable to create branch %s)\n' "$repo" "$BRANCH"
    had_failure=1
    return 0
  fi

  content_b64=$(caller_workflow_content | base64 | tr -d '\r\n')
  file_payload=$(jq -n \
    --arg message "$pr_title" \
    --arg content "$content_b64" \
    --arg branch "$BRANCH" \
    '{message: $message, content: $content, branch: $branch}')
  if ! gh api -X PUT "repos/${ORG}/${repo}/contents/${WORKFLOW_PATH}" --input - <<<"$file_payload" >/dev/null 2>&1; then
    printf 'FAIL %s (unable to commit %s on %s)\n' "$repo" "$WORKFLOW_PATH" "$BRANCH"
    had_failure=1
    return 0
  fi

  pr_payload=$(jq -n \
    --arg title "$pr_title" \
    --arg head "$BRANCH" \
    --arg base "$default_branch" \
    --arg body "$pr_body" \
    '{title: $title, head: $head, base: $base, body: $body, draft: true}')
  if ! pr_resp=$(gh api -X POST "repos/${ORG}/${repo}/pulls" --input - <<<"$pr_payload" 2>&1); then
    printf 'FAIL %s (unable to open draft PR from %s)\n' "$repo" "$BRANCH"
    had_failure=1
    return 0
  fi

  pr_url=$(jq -r '.html_url // ""' <<<"$pr_resp")
  printf 'OPENED %s %s\n' "$repo" "$pr_url"
}

if [[ ${#target_repos[@]} -gt 0 ]]; then
  for repo in "${target_repos[@]}"; do
    if ! repo_json=$(gh api "repos/${ORG}/${repo}" 2>&1); then
      printf 'FAIL %s (unable to fetch repository metadata)\n' "$repo"
      had_failure=1
      continue
    fi
    process_repo_json "$repo_json"
  done
else
  if ! repos_stream=$(gh api --paginate "orgs/${ORG}/repos?per_page=100" --jq '.[] | @json' 2>&1); then
    printf 'FAIL %s (unable to list organization repositories)\n' "$ORG"
    exit 1
  fi
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    process_repo_json "$line"
  done <<<"$repos_stream"
fi

exit "$had_failure"
