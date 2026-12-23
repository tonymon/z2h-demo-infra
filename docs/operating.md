# Operating z2h-demo-infra

How to bootstrap an AWS account for these demos, wire up GitHub, and move to a
new account later. Run everything from a machine with the AWS CLI, Terraform
>= 1.10 and `gh`.

## 1. local.mk (gitignored)

Every Makefile target reads machine-specific values from `local.mk`, which is
never committed:

```make
PROFILE      = <named AWS CLI profile for the demo account>
EXPECTED     = <12-digit account id>
OIDC_REPO    = <owner>@<owner_id>/<repo>@<repo_id>
BUDGET_EMAIL = <where budget alarms go>
```

`OIDC_REPO` is the repo part of the `sub` claim GitHub puts in this repo's
OIDC tokens, in ID form. Get it for your repo (or fork) with:

```bash
gh api repos/<owner>/<repo> --jq '"\(.owner.login)@\(.owner.id)/\(.name)@\(.id)"'
```

Then check the profile resolves to the intended account:

```bash
make whoami   # must print OK
```

## 2. Bootstrap (once per account)

```bash
aws iam list-open-id-connect-providers --profile <PROFILE>
make bootstrap-plan    # review: state bucket, OIDC provider, 2 roles, budget
make bootstrap-apply
```

An account can hold only one IAM OIDC provider for
`token.actions.githubusercontent.com`. If the first command already lists one
that another stack owns, do not let two tools manage it: change bootstrap to
look it up with a data source instead of creating it.

Bootstrap state is **local** (`bootstrap/terraform.tfstate`, gitignored). Back
it up, or migrate it into the state bucket with an `s3` backend and
`terraform init -migrate-state`. Losing it orphans the OIDC provider and roles
from Terraform.

## 3. GitHub configuration

```bash
R=<owner>/<repo>
cd bootstrap
gh secret set AWS_ROLE_PLAN_ARN  -R $R -b "$(terraform output -raw plan_role_arn)"
gh secret set AWS_ROLE_APPLY_ARN -R $R -b "$(terraform output -raw apply_role_arn)"
gh secret set TF_STATE_BUCKET    -R $R -b "$(terraform output -raw state_bucket)"
gh secret set AWS_ACCOUNT_ID     -R $R -b "$(aws sts get-caller-identity --profile <PROFILE> --query Account --output text)"
gh variable set FOUNDATION_MODEL -R $R -b "<model or inference-profile id>"

gh api -X PUT repos/$R/environments/demo-reaper
gh api -X PUT repos/$R/environments/demo -F 'reviewers[][type]=User' -F 'reviewers[][id]=<your GitHub user id>'
```

Then limit both environments' deployment branches to `main` in the repo
settings, and apply the rest of the README's recommended GitHub settings.

`FOUNDATION_MODEL` must be a model the account can invoke in us-east-1. Most
Bedrock models are available by default; Anthropic models need the one-time
use-case form in the Bedrock console first.

## 4. Verify

1. Run **reaper** by hand (`gh workflow run reaper -R $R`). Against empty state
   it destroys nothing and proves the apply role and environment trust.
2. Open a PR touching `demos/` and confirm **plan** passes.
3. Run **demo-up**, approve it, then **demo-down**.

If a run fails at `AssumeRoleWithWebIdentity`, compare the `sub` in the
CloudTrail event against `OIDC_REPO`.

## Moving to a new AWS account

1. In the old account: run **demo-down** (or let the reaper run), then
   `terraform destroy` in `bootstrap/` with the old `local.mk` values. Empty
   the versioned state bucket first or the destroy fails on it.
2. Update `local.mk` with the new `PROFILE` and `EXPECTED`.
3. Repeat steps 2 to 4 above. All four secrets change; `FOUNDATION_MODEL`
   and the environments stay.

## Local demo runs (optional)

```bash
make plan MODEL=<model-or-inference-profile-id>
make up   MODEL=<model-or-inference-profile-id>
make down
```

## Local web UI

A chat page on your own machine for showing the agent in a meeting, in place of a
terminal script. It calls the harness with your SSO profile, binds to 127.0.0.1
only, and creates nothing in AWS.

```bash
aws sso login --profile z2h        # or your alias
make ui PROFILE=z2h                # http://127.0.0.1:8765
```

- Start it before or after **demo-up**. It finds the harness by name every
  minute, so a new harness ID after each demo-up needs no edit and no restart.
  Until the harness exists, the page says the agent is not running.
- It sends only the visitor's message. The model, prompt and tools come from
  Terraform; the bridge never passes overrides to `InvokeHarness`.
- The cost under each reply is an estimate from token counts at list price
  (Claude Sonnet 4.6 by default). A US cross-region inference profile can cost
  more; set `Z2H_PRICE_INPUT`, `Z2H_PRICE_OUTPUT`, `Z2H_PRICE_CACHE_READ` and
  `Z2H_PRICE_CACHE_WRITE` (USD per million tokens) to match the Bedrock pricing
  page. Cost Explorer and AgentCore Observability remain the bill.
- Only the page it serves can call it: requests from other origins or hosts
  are refused, so another browser tab cannot spend tokens on your account.
- `make ui-test` runs its tests offline.
