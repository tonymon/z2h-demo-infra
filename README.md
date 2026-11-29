# z2h-demo-infra

Ephemeral, auditable AWS demos for [Zero to Hero AI](https://zero2heroai.com).
Every demo is deployed from a pull request, shown, and destroyed. Nothing
stays running, no long-lived AWS keys exist, and every run leaves a cost receipt.

This is the proof layer behind the content series: *deploy, demo, destroy,
show the bill.*

## What is in the box

| Path | Purpose |
|---|---|
| `bootstrap/` | Applied once by hand: S3 state bucket, GitHub OIDC trust, a read-only **plan** role, a scoped **apply** role, and a monthly budget alarm. |
| `modules/agentcore-harness/` | A Bedrock AgentCore harness (AWS's managed agent loop) and its least-privilege execution role. |
| `demos/bedrock-agent/` | Root stack for demo 1. Remote state in S3 with native locking. |
| `.github/workflows/plan.yml` | On PRs: format check, Checkov scan, validate, plan with a **read-only** role. |
| `.github/workflows/apply.yml` | Manual `demo-up`, behind the `demo` environment's required reviewer. |
| `.github/workflows/destroy.yml` | Manual `demo-down`, same gate. |
| `.github/workflows/reaper.yml` | Nightly destroy of every demo stack (`demo-reaper` environment, no approver). |
| `modules/agentcore-harness/cost.tf` | Tagged application inference profile, runtime log group, cost dashboard and hourly cost alarm. |
| `docs/operating.md` | How to bootstrap an account, wire up GitHub, and re-bootstrap into a new account. |

## How a demo flows

```
PR touching demos/ or modules/
  └─ plan.yml: fmt → Checkov → validate → plan   (plan role, read-only, no state lock)
merge to main
  └─ demo-up (manual) → approval on `demo` env → apply   (apply role)
record the demo
  └─ demo-down (manual) → approval → destroy
nightly
  └─ reaper → destroy every demo stack, idempotent   (`demo-reaper` env, no approver)
```

## Zero-trust properties (and where each one lives)

- **No stored credentials.** GitHub mints a short-lived OIDC token per run. AWS
  trusts only this repo, pinned by owner and repo ID, and only specific
  contexts (`pull_request`, `environment:demo`, `environment:demo-reaper`).
  See `bootstrap/main.tf`.
- **Separation of duties.** Pull requests can only *read* (plan role).
  Changes require a human approval on the `demo` environment.
- **Blast-radius limits.** The apply role can only touch AgentCore resources in
  this account and region and IAM roles named `z2h-demo-*`, and can only pass
  those roles to AgentCore.
- **Wrong-account protection.** The providers set `allowed_account_ids`; the
  Makefile verifies the named profile's account before every command and never
  uses the default profile.
- **Nothing lingers.** Nightly reaper plus monthly budget alarms. The runtime
  log group is owned by Terraform (7-day retention), so destroy removes it.
- **Policy as code.** Checkov runs on every PR (soft-fail at first; flip to
  hard-fail once findings are triaged).

## Least-privilege notes

- The **plan** role can read only the Terraform state object, AgentCore harness
  metadata and the `z2h-demo-*` IAM roles. It cannot read application data such
  as DynamoDB tables or other S3 objects.
- The **apply** role can create and delete only AgentCore harnesses (with the
  runtime, workload identity and memory a harness creates) and IAM roles named
  `z2h-demo-*`, and may pass them only to AgentCore. It is explicitly denied
  `InvokeHarness`, `InvokeAgentRuntime` and `InvokeAgentRuntimeCommand`, so CI
  can deploy the agent but never talk to it.

## Why AgentCore and not Bedrock Agents

Bedrock Agents became "Bedrock Agents Classic" on July 30, 2026 and no longer
accepts new agents from accounts without Agents use in the previous 12 months
(`CreateAgent` returns 403 "Bedrock Agents is in Maintenance Mode"). AWS points
new work to Bedrock AgentCore. The harness is its config-only option: model,
system prompt and limits, with no code or container to build.

Design choices in `modules/agentcore-harness/`:

- **Memory disabled.** Nothing a visitor says outlives the demo, and there is no
  memory resource to pay for or clean up.
- **Caps** on iterations, output tokens, invocation time and session lifetime,
  so a public demo cannot run up a bill.
- **Tools locked down.** An omitted `allowed_tools` gives the harness's full
  built-in set (shell, filesystem, web_fetch, subagent) and about 3,000 extra
  input tokens per model call. The demo allows only `todo_write`.
- **Public network mode.** VPC mode needs ECR, S3 and Bedrock endpoints, which
  cost money around the clock; add it as a separate hardened module.

## Monitoring what it costs

The question this demo answers for a customer: *"If I put an agent like this on
my landing page, how do I know what it costs?"* Three layers, from slowest and
most accurate to fastest and most detailed:

| Layer | Source | Lag | Answers |
|---|---|---|---|
| Billing truth | Cost Explorer / CUR 2.0 / Budgets, by `Project`, `Demo`, `Customer` tags | ~24 h | What did it actually cost this month? |
| Leading indicator | `AWS/Bedrock` token metrics x configured price, on a CloudWatch dashboard with an hourly alarm | minutes | Is it costing more than expected right now? |
| Per conversation | X-Ray Transaction Search spans in `aws/spans` (`gen_ai.usage.*` token counts) | minutes | Which conversation was expensive, and why? |

The piece that makes the first layer work is the **application inference
profile**. On-demand Bedrock token spend does not carry the caller's resource
tags; spend made through a tagged application inference profile does. The
harness calls the profile, not the model, so the model line on the bill splits
by tag like everything else.

The estimate on the dashboard is tokens x the price you configure. It is a
leading indicator, not the bill, and it covers model tokens only (not AgentCore
runtime compute). Budgets alert after the fact and are not a spending cap; the
caps that actually bound spend are the harness limits (iterations, output
tokens, timeouts, session lifetime).

Observability has its own cost: spans are billed as CloudWatch Logs ingestion,
and only 1% of traces are indexed as trace summaries (the free tier).

### Your account or ours

- **The customer hosts it.** Everything lands in their account and their bill:
  the same profile, dashboard, alarm and tag-filtered budget, delivered as the
  Terraform in this repo.
- **We run it for them.** One AWS account per customer under AWS Organizations.
  Consolidated billing splits cost by account with no dependence on tagging
  discipline, and Bedrock quotas are isolated, so one customer's traffic cannot
  throttle another's. Pooling several customers in one account and charging
  back by the `Customer` tag works for small cases, but one untagged resource
  or one shared profile makes the chargeback wrong, and quotas are shared.

## Recording a demo (the cost-receipt format)

1. Open a PR touching `demos/` and show the plan and the Checkov output.
2. Merge, run **demo-up**, approve it.
3. Demo the agent for 60 seconds.
4. Run **demo-down**.
5. Show the cost dashboard (`terraform output cost_dashboard_url`) while the
   agent is live, then end on Cost Explorer filtered by tag `Project = z2h-demo-infra` (cost
   allocation tags must be activated in Billing; data lags up to ~24 hours, so
   show the previous day's receipt or the budget page if needed).

## Use it in your own account

Fork the repo, then follow [`docs/operating.md`](docs/operating.md). Nothing in
this repo is tied to a specific AWS account: the account ID, CLI profile, OIDC
repo identity and alert email all come from your gitignored `local.mk` or from
GitHub secrets. Two things a fork must change:

- `OIDC_REPO` must be **your fork's** ID-form identity
  (`owner@owner_id/repo@repo_id`). Using someone else's makes every CI run fail
  at `AssumeRoleWithWebIdentity`.
- Use a dedicated AWS account for demos (AWS Organizations), not one that hosts
  anything you care about.

## Recommended GitHub settings

- Two-factor authentication on every account with write access.
- Code security: **secret scanning** and **push protection** on.
- Environments `demo` and `demo-reaper`: deployment branches limited to `main`;
  `demo` has a required reviewer.
- Actions > General: require approval for outside collaborators; default
  workflow permissions read-only.
- Branch protection on `main`: pull request required before merging.
- No deploy keys and no personal access tokens stored as secrets.

## Roadmap

- Tighten the apply role with IAM Access Analyzer policy generation from the
  CloudTrail of real demo runs.
- Connect demo module (chat-only first; check current Connect pricing before
  adding phone numbers or voice).
- Dependabot for `github-actions` (actions are pinned to commit SHAs and should
  be refreshed deliberately).

## Contributing

Keep the repo public-safe: no account IDs, no real client data, nothing tied to
any employer. Account-specific values belong in `local.mk` or GitHub secrets.
