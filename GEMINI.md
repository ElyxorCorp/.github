# ElyxorCorp/.github

Organization-wide reusable GitHub Actions workflows for `ElyxorCorp`. Tracks `main` (protected by a PR ruleset).

## Rules

- **Public repository — no sensitive or internal information.** `ElyxorCorp/.github` is public so both public and private `ElyxorCorp` repositories can call its reusable workflows. Never put any of the following in files, commit messages, branch names, PR titles or descriptions, or comments in this repository:
  - Secrets, API keys, tokens, or credentials.
  - Spend limits, dollar amounts, usage or billing figures, or account/financial details.
  - Private repository names, AWS account IDs, internal hostnames, or internal architecture details.
  - Internal URLs (Jira, Confluence, Slack, Bitbucket, internal tools), internal tracker keys (such as Jira keys), or internal email addresses.
  - Client, customer, or non-public company information.
- **Issue references.** Because this repository is public, commits, branches, and pull requests may reference only GitHub issues from `ElyxorCorp/.github` itself (for example `Closes #<n>`), never external or internal tracker keys.
- **Conventional Commits.** Every non-merge commit subject and every pull request title must follow Conventional Commits (`<type>[optional (<scope>)][!]: <description>`, with `<type>` in `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`, `build`, `ci`, `chore`, `revert`). Enable the local commit-msg hook after cloning (bash): `git config core.hooksPath .githooks`. CI enforces the same check via `.github/workflows/pr-checks.yml` (`conventional-commits`).
- **Allowed identifiers.** Public GitHub references, opted-in public GitHub usernames in workflow filters, SHA-pinned public Actions, and non-secret OIDC federation IDs (`anthropic_organization_id`, `anthropic_workspace_id`, `anthropic_service_account_id`, `anthropic_federation_rule_id`) required by `claude-code-action`.
- **Workflow and script hygiene.** Pin every `uses:` action to a 40-character commit SHA, set top-level `permissions: {}`, and pass `actionlint` and `shellcheck` before opening a PR. Scripts that mutate external state must default to read-only dry-run with no arguments, require `--execute` for writes, and exit `2` on unknown arguments.
