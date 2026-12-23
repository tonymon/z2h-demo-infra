# Local helpers. Every target first proves it is talking to the intended account.
# The default AWS profile is never used: PROFILE is always passed explicitly.
# Put machine-specific values in local.mk (gitignored):
#   PROFILE      = <named AWS CLI profile>
#   EXPECTED     = <12-digit account id>
#   OIDC_REPO    = <owner>@<owner_id>/<repo>@<repo_id>   (bootstrap only)
#   BUDGET_EMAIL = alerts@example.com                     (bootstrap only)
-include local.mk

PROFILE    ?=
EXPECTED   ?=
DEMO       ?= bedrock-agent
REGION     ?= us-east-1
BUCKET     ?= z2h-demo-tfstate-$(EXPECTED)
MODEL      ?=
OIDC_REPO  ?=
BUDGET_EMAIL ?=

.PHONY: whoami
whoami:
	@test -n "$(PROFILE)" || (echo "Set PROFILE=<named AWS CLI profile> in local.mk"; exit 1)
	@test -n "$(EXPECTED)" || (echo "Set EXPECTED=<account id> in local.mk"; exit 1)
	@ACCT=$$(aws sts get-caller-identity --profile $(PROFILE) --query Account --output text); \
	if [ "$$ACCT" != "$(EXPECTED)" ]; then \
	  echo "REFUSING: profile '$(PROFILE)' is account $$ACCT, expected $(EXPECTED)"; exit 1; \
	fi; \
	echo "OK: profile '$(PROFILE)' -> account $$ACCT (intended account)"

.PHONY: bootstrap-check bootstrap-plan bootstrap-apply
bootstrap-check:
	@test -n "$(OIDC_REPO)" || (echo "Set OIDC_REPO=<owner>@<owner_id>/<repo>@<repo_id> in local.mk (see docs/operating.md)"; exit 1)
	@test -n "$(BUDGET_EMAIL)" || (echo "Set BUDGET_EMAIL in local.mk"; exit 1)

bootstrap-plan: whoami bootstrap-check
	cd bootstrap && terraform init && terraform plan -var="aws_profile=$(PROFILE)" -var="expected_account_id=$(EXPECTED)" -var="budget_email=$(BUDGET_EMAIL)" -var="github_oidc_repo=$(OIDC_REPO)"

bootstrap-apply: whoami bootstrap-check
	cd bootstrap && terraform init && terraform apply -var="aws_profile=$(PROFILE)" -var="expected_account_id=$(EXPECTED)" -var="budget_email=$(BUDGET_EMAIL)" -var="github_oidc_repo=$(OIDC_REPO)"

define TF_INIT
cd demos/$(DEMO) && terraform init -reconfigure \
  -backend-config="bucket=$(BUCKET)" \
  -backend-config="key=demos/$(DEMO)/terraform.tfstate" \
  -backend-config="region=$(REGION)" \
  -backend-config="use_lockfile=true"
endef

.PHONY: plan up down
plan: whoami
	@test -n "$(MODEL)" || (echo "Set MODEL=<model or inference-profile id>"; exit 1)
	$(TF_INIT)
	cd demos/$(DEMO) && terraform plan -var="aws_profile=$(PROFILE)" -var="expected_account_id=$(EXPECTED)" -var="foundation_model=$(MODEL)"

up: whoami
	@test -n "$(MODEL)" || (echo "Set MODEL=<model or inference-profile id>"; exit 1)
	$(TF_INIT)
	cd demos/$(DEMO) && terraform apply -var="aws_profile=$(PROFILE)" -var="expected_account_id=$(EXPECTED)" -var="foundation_model=$(MODEL)"

down: whoami
	$(TF_INIT)
	cd demos/$(DEMO) && terraform destroy -var="aws_profile=$(PROFILE)" -var="expected_account_id=$(EXPECTED)" -var="foundation_model=$(or $(MODEL),unused)"

# Local web UI for the demo agent: http://127.0.0.1:8765, signed by PROFILE.
# Start it any time; it shows "not running" until demo-up has created the harness.
.PHONY: ui ui-test
ui: whoami
	@command -v uv >/dev/null || (echo "Install uv first: brew install uv"; exit 1)
	cd ui/local && uv run python server.py --profile $(PROFILE) --region $(REGION)

ui-test:
	cd ui/local && uv run --group dev pytest -q
