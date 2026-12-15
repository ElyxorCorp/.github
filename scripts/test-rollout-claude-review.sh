#!/usr/bin/env bash
# Offline unit tests for scripts/rollout-claude-review.sh using a stubbed gh CLI.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROLLOUT="${SCRIPT_DIR}/rollout-claude-review.sh"

tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT

export STUB_LOG="${tmpdir}/gh.log"
: >"$STUB_LOG"

cat >"${tmpdir}/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

method="GET"
endpoint=""
jq_expr=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    api)
      shift
      ;;
    --paginate)
      shift
      ;;
    -X)
      method="$2"
      shift 2
      ;;
    --jq)
      jq_expr="$2"
      shift 2
      ;;
    --input)
      cat >/dev/null
      shift 2
      ;;
    *)
      endpoint="$1"
      shift
      ;;
  esac
done

printf '%s %s\n' "$method" "$endpoint" >>"$STUB_LOG"

case "${method} ${endpoint}" in
  "GET orgs/ElyxorCorp/repos?per_page=100")
    raw='[
      {"name":".github","archived":false,"disabled":false,"fork":false,"default_branch":"main"},
      {"name":"some-fork","archived":false,"disabled":false,"fork":true,"default_branch":"master"},
      {"name":"some-archived","archived":true,"disabled":false,"fork":false,"default_branch":"main"},
      {"name":"already-onboarded","archived":false,"disabled":false,"fork":false,"default_branch":"main"},
      {"name":"cachethq-swagger","archived":false,"disabled":false,"fork":false,"default_branch":"dev"}
    ]'
    if [[ -n "$jq_expr" ]]; then
      jq -r "$jq_expr" <<<"$raw"
    else
      printf '%s\n' "$raw"
    fi
    ;;
  "GET repos/ElyxorCorp/cachethq-swagger")
    printf '{"name":"cachethq-swagger","archived":false,"disabled":false,"fork":false,"default_branch":"dev"}\n'
    ;;
  "GET repos/ElyxorCorp/already-onboarded/git/ref/heads/main"|\
  "GET repos/ElyxorCorp/cachethq-swagger/git/ref/heads/dev")
    printf '{"object":{"sha":"0123456789abcdef0123456789abcdef01234567"}}\n'
    ;;
  "GET repos/ElyxorCorp/already-onboarded/contents/.github/workflows/claude-review.yml?ref=main")
    printf '{"path":".github/workflows/claude-review.yml"}\n'
    ;;
  "GET repos/ElyxorCorp/cachethq-swagger/contents/.github/workflows/claude-review.yml?ref=dev"|\
  "GET repos/ElyxorCorp/cachethq-swagger/git/ref/heads/ci/claude-review-caller")
    printf 'gh: Not Found (HTTP 404)\n' >&2
    exit 1
    ;;
  "GET repos/ElyxorCorp/cachethq-swagger/pulls?state=open&head=ElyxorCorp:ci/claude-review-caller&per_page=1")
    printf '[]\n'
    ;;
  "POST repos/ElyxorCorp/cachethq-swagger/git/refs")
    printf '{"ref":"refs/heads/ci/claude-review-caller"}\n'
    ;;
  "PUT repos/ElyxorCorp/cachethq-swagger/contents/.github/workflows/claude-review.yml")
    printf '{"content":{"path":".github/workflows/claude-review.yml"}}\n'
    ;;
  "POST repos/ElyxorCorp/cachethq-swagger/pulls")
    printf '{"html_url":"https://github.com/ElyxorCorp/cachethq-swagger/pull/99"}\n'
    ;;
  *)
    printf 'unexpected stub call: %s %s\n' "$method" "$endpoint" >&2
    exit 1
    ;;
esac
EOF
chmod +x "${tmpdir}/gh"

export PATH="${tmpdir}:${PATH}"

# 1. Unknown flag exits 2 with zero API calls.
set +e
bash "$ROLLOUT" --bogus 2>/dev/null
rc=$?
set -e
[[ "$rc" -eq 2 ]] || { echo "FAIL: expected exit 2 on --bogus, got $rc" >&2; exit 1; }
[[ ! -s "$STUB_LOG" ]] || { echo "FAIL: --bogus made API calls" >&2; exit 1; }

# 2. Hostile --repo values exit 2 with zero API calls.
for bad_args in "--repo ../evil" "--repo=foo/bar" "--repo bad;cmd"; do
  set +e
  # shellcheck disable=SC2086
  bash "$ROLLOUT" $bad_args 2>/dev/null
  rc=$?
  set -e
  [[ "$rc" -eq 2 ]] || { echo "FAIL: expected exit 2 on '$bad_args', got $rc" >&2; exit 1; }
done
[[ ! -s "$STUB_LOG" ]] || { echo "FAIL: invalid args made API calls" >&2; exit 1; }

# 3. Zero-arg dry-run prints only WOULD, SKIP, or FAIL lines and performs zero writes.
dry_out="$(bash "$ROLLOUT")"
if grep -vE '^(WOULD|SKIP|FAIL) ' <<<"$dry_out" >/dev/null; then
  echo "FAIL: dry-run printed unexpected lines:" >&2
  printf '%s\n' "$dry_out" >&2
  exit 1
fi
grep -q '^SKIP \.github ' <<<"$dry_out"
grep -q '^SKIP some-fork ' <<<"$dry_out"
grep -q '^SKIP some-archived ' <<<"$dry_out"
grep -q '^SKIP already-onboarded ' <<<"$dry_out"
grep -q '^WOULD cachethq-swagger ' <<<"$dry_out"
if grep -E '^(POST|PUT|PATCH|DELETE) ' "$STUB_LOG" >/dev/null; then
  echo "FAIL: dry-run performed write API calls" >&2
  exit 1
fi

# 4. --execute --repo cachethq-swagger creates branch, commits caller, and opens draft PR.
: >"$STUB_LOG"
exec_out="$(bash "$ROLLOUT" --execute --repo cachethq-swagger)"
grep -q '^OPENED cachethq-swagger https://github.com/ElyxorCorp/cachethq-swagger/pull/99$' <<<"$exec_out"
grep -q '^POST repos/ElyxorCorp/cachethq-swagger/git/refs$' "$STUB_LOG"
grep -q '^PUT repos/ElyxorCorp/cachethq-swagger/contents/.github/workflows/claude-review.yml$' "$STUB_LOG"
grep -q '^POST repos/ElyxorCorp/cachethq-swagger/pulls$' "$STUB_LOG"

echo "PASS: all rollout-claude-review tests passed"
