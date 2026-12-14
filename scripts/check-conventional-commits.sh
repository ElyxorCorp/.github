#!/usr/bin/env bash
# Validate Conventional Commit formatting and block external tracker keys.

set -euo pipefail

readonly CC_REGEX='^(feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert)(\([a-z0-9._/-]+\))?!?: [^ ].*$'
readonly ALLOWED_ACRONYM_REGEX='^(SHA|UTF|ISO|RFC|CVE|CWE|AES|RSA|ECDSA|TLS|HTTP|FIPS|NIST|PKCS|POSIX|ASCII|BASE)-[0-9]+$'

usage() {
  cat <<'EOF'
Usage:
  scripts/check-conventional-commits.sh --pr-title <title>
  scripts/check-conventional-commits.sh --commit-message <message>
  scripts/check-conventional-commits.sh --commit-file <path>
EOF
}

die_usage() {
  printf 'error: %s\n' "$1" >&2
  exit 2
}

check_no_external_keys() {
  local label="$1"
  local text="$2"
  local token

  while IFS= read -r token; do
    [[ -n "$token" ]] || continue
    if [[ ! "$token" =~ $ALLOWED_ACRONYM_REGEX ]]; then
      printf 'FAIL [%s]: external tracker key "%s" is not allowed in this public repository; use local #<issue> only\n' "$label" "$token" >&2
      return 1
    fi
  done < <(grep -oE '\b[A-Z][A-Z0-9_]+-[0-9]+\b' <<<"$text" || true)

  return 0
}

validate_message() {
  local mode="$1"
  local label="$2"
  local full_text="$3"
  local subject

  full_text="${full_text//$'\r'/}"
  subject="$(head -n 1 <<<"$full_text")"

  if [[ -z "$subject" ]]; then
    printf 'FAIL [%s]: empty subject\n' "$label" >&2
    return 1
  fi

  if [[ "$mode" == "commit" ]] && [[ "$subject" =~ ^Merge\  ]]; then
    check_no_external_keys "$label" "$full_text"
    return $?
  fi

  if [[ ! "$subject" =~ $CC_REGEX ]]; then
    printf 'FAIL [%s]: "%s" does not match Conventional Commits (<type>[optional (<scope>)][!]: <description>)\n' "$label" "$subject" >&2
    return 1
  fi

  check_no_external_keys "$label" "$full_text"
}

[[ $# -ge 2 ]] || {
  if [[ $# -eq 1 ]] && [[ "$1" == "-h" || "$1" == "--help" ]]; then
    usage
    exit 0
  fi
  die_usage "missing required arguments"
}

case "$1" in
  --pr-title)
    [[ $# -eq 2 ]] || die_usage "--pr-title takes exactly one value"
    validate_message "pr-title" "PR title" "$2"
    ;;
  --commit-message)
    [[ $# -eq 2 ]] || die_usage "--commit-message takes exactly one value"
    validate_message "commit" "commit" "$2"
    ;;
  --commit-file)
    [[ $# -eq 2 ]] || die_usage "--commit-file takes exactly one path"
    [[ -f "$2" ]] || die_usage "commit message file not found: $2"
    cleaned="$(grep -v '^#' "$2" || true)"
    validate_message "commit" "commit-msg" "$cleaned"
    ;;
  *)
    die_usage "unknown argument: $1"
    ;;
esac
