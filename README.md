# ElyxorCorp Shared GitHub Workflows

Organization-wide reusable GitHub Actions workflows for `ElyxorCorp`.

> **Public repository notice:** `ElyxorCorp/.github` is intentionally public so both public and private `ElyxorCorp` repositories can call its reusable workflows. Never commit secrets, spend figures, private repository names, or internal URLs here.

## How it works

`.github/workflows/claude-pr-review.yml` is a reusable workflow (`on: workflow_call`) that runs `anthropics/claude-code-action` (SHA-pinned) on `pull_request` `review_requested` events.

1. **Caller trigger:** An onboarded repository defines `.github/workflows/claude-review.yml`, which triggers on `pull_request: [review_requested]` and calls `ElyxorCorp/.github/.github/workflows/claude-pr-review.yml@main`.
2. **Filter:** The `review` job runs only when all three conditions hold:
   - The pull request is not a draft (`!github.event.pull_request.draft`).
   - The head branch lives in the target repository, not a fork (`github.event.pull_request.head.repo.full_name == github.repository`).
   - The newly requested reviewer (`github.event.requested_reviewer.login`) is in the opted-in reviewer allowlist in `claude-pr-review.yml`.
3. **Authentication:** No static `ANTHROPIC_API_KEY` secret is stored in GitHub. The workflow requests a short-lived GitHub Actions OIDC token (`id-token: write`) and exchanges it through Claude Console Workload Identity Federation (WIF). The WIF federation rule requires both `repository_owner = ElyxorCorp` and `job_workflow_ref = ElyxorCorp/.github/.github/workflows/claude-pr-review.yml@refs/heads/main`, so calls outside `ElyxorCorp` or from workflows other than `claude-pr-review.yml@main` fail authentication.
4. **Review output:** Claude inspects the full PR diff at head, reads existing PR comments and reviews to avoid repeating prior inline findings, posts inline comments only for newly introduced concrete defects, and posts a single summary comment titled `Claude review of <sha7>` with `New`, `Still open`, and `Fixed` sections.

## Adding a reviewer

Reviews are opt-in per reviewer. To add your GitHub username:

1. Create a branch in `ElyxorCorp/.github` and edit `.github/workflows/claude-pr-review.yml`.
2. Add your GitHub login to the JSON array in the `review` job's `if:` condition:
   ```yaml
   contains(fromJSON('["petebuletza", "your-github-login"]'), github.event.requested_reviewer.login)
   ```
3. Open a pull request against `main`, get an approving review required by the `main` branch ruleset, and merge. Every onboarded repository picks up the updated allowlist automatically on the next `review_requested` event.

## Onboarding a repo

Onboarding requires two steps: granting the Claude GitHub App access to the repository, and merging the caller workflow.

1. **Enable the Claude GitHub App for the repository:**
   In GitHub **Organization settings > GitHub Apps > Claude > Configure**, keep **Only select repositories** selected and add the target repository.
2. **Preview the rollout (dry-run by default)** (bash):
   ```bash
   bash scripts/rollout-claude-review.sh
   ```
   Or target a single repository (bash):
   ```bash
   bash scripts/rollout-claude-review.sh --repo <repo-name>
   ```
   The dry run performs read-only GitHub API checks and prints `WOULD`, `SKIP`, or `FAIL` for each repository.
3. **Open the draft pull request** (bash):
   ```bash
   bash scripts/rollout-claude-review.sh --execute --repo <repo-name>
   ```
   This creates branch `ci/claude-review-caller`, commits `.github/workflows/claude-review.yml`, and opens a draft pull request against the repository's default branch.
4. **Verify and merge:** Request review from an opted-in reviewer on the rollout PR (after marking it ready for review) to confirm the caller job runs and posts a summary, then merge.

## Opting out

- **Per reviewer:** Open a PR to `ElyxorCorp/.github` removing your GitHub login from the `fromJSON('[...]')` array in `.github/workflows/claude-pr-review.yml`.
- **Per pull request:** Keep the PR in **Draft** state while iterating, or do not request review from an opted-in reviewer until you want a Claude pass.
- **Per repository:** Delete `.github/workflows/claude-review.yml` in a PR on that repository and remove the repository from **Organization settings > GitHub Apps > Claude > Configure**.

## Cost limits

Usage and spend are bounded at both the platform and workflow layers:

- **Dedicated workspace cap:** Federated tokens authenticate to a dedicated Claude Console service account in an isolated workspace configured with a hard monthly spend limit and admin alert threshold.
- **Selected-repository app scope:** The Claude GitHub App is restricted to explicitly selected repositories in `ElyxorCorp`, never organization-wide automatic enrollment.
- **Strict event & reviewer gating:** Runs trigger only on `pull_request` `review_requested` events for non-draft, in-repository PRs where the specific requested reviewer is opted in—pushes (`synchronize`), draft PRs, forks, and non-opted-in reviewers trigger zero Claude tokens.
- **Concurrency cancellation:** `concurrency` (`claude-review-<pr>`) cancels any in-progress review on the same PR when a newer review request arrives.
- **Per-run bounds:** Each job enforces `timeout-minutes: 15`, `--max-turns` (default `25`), and short-lived WIF tokens (`1800s`).
