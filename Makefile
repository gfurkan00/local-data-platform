# Single entry point for the stack, used the same way by a person and by the pipeline.
# Run `make` or `make help` for the list of targets.

.DEFAULT_GOAL := help

TERRAFORM ?= terraform
export TF_IN_AUTOMATION := 1

INFRA := $(TERRAFORM) -chdir=infra
CONFIG := $(TERRAFORM) -chdir=config
MONITORING := $(TERRAFORM) -chdir=monitoring

# -lockfile=readonly: a provider that does not match the committed lock file is an
# error, not a silent upgrade.
INIT_FLAGS := -input=false -lockfile=readonly
APPLY_FLAGS := -input=false -auto-approve

# Name prefix of the Docker objects, read from the state so it follows var.project.
# With no state Terraform prints nothing and exits 0: `or` falls back to the default
# name in that case too, so `status` and `logs` still find the objects.
PROJECT = $(or $(shell $(INFRA) output -raw project 2>/dev/null),ldp)

# Lint tools run from images pinned by tag and digest: nothing to install, and the
# checks are identical on a laptop and in the pipeline.
TFLINT_IMAGE := ghcr.io/terraform-linters/tflint:v0.66.0@sha256:65b9944a9274c4989492c1d79998c2801664bf8a55fddb4bd3a9e6d73a006ddc
TRIVY_IMAGE := aquasec/trivy:0.76.2@sha256:8f6bb947dbc528902e11f2f5be52f7b519f6a39d5d148f41166f2040499768fb
SHELLCHECK_IMAGE := koalaman/shellcheck:v0.11.0@sha256:61862eba1fcf09a484ebcc6feea46f1782532571a34ed51fedf90dd25f925a8d
ACTIONLINT_IMAGE := rhysd/actionlint:1.7.12@sha256:b1934ee5f1c509618f2508e6eb47ee0d3520686341fec936f3b79331f9315667
LINT_RUN := docker run --rm --volume "$(CURDIR):/src:ro" --workdir /src

.PHONY: help up plan verify test-persistence down destroy status logs credentials fmt lint

help: ## List the available targets
	@awk 'BEGIN {FS = ":.*## "} /^[a-z-]+:.*## / {printf "  %-18s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

# Three applies in sequence: the MinIO and PostgreSQL providers used by config/ need the
# servers created by infra/ to be already listening, and the exporter of monitoring/
# logs in with a role created by config/.
up: ## Deploy the stack: containers, then bucket, users and databases, then monitoring
	$(INFRA) init $(INIT_FLAGS)
	$(INFRA) apply $(APPLY_FLAGS)
	$(CONFIG) init $(INIT_FLAGS)
	$(CONFIG) apply $(APPLY_FLAGS)
	$(MONITORING) init $(INIT_FLAGS)
	$(MONITORING) apply $(APPLY_FLAGS)

# -detailed-exitcode makes `terraform plan` exit with 2 when something would change:
# right after `make up` this must not happen, which is the test for idempotency.
plan: ## Fail if anything would change: after `make up` nothing must
	$(INFRA) init $(INIT_FLAGS)
	$(INFRA) plan -input=false -detailed-exitcode
	$(CONFIG) init $(INIT_FLAGS)
	$(CONFIG) plan -input=false -detailed-exitcode
	$(MONITORING) init $(INIT_FLAGS)
	$(MONITORING) plan -input=false -detailed-exitcode

verify: ## Check ports, bucket access, database logins, isolation and monitoring
	@scripts/verify.sh

test-persistence: ## Write a marker, run down and up, check the marker survived
	@MAKE="$(MAKE)" scripts/test-persistence.sh

# Not `terraform destroy`: the PostgreSQL superuser password is fixed when the volume is
# first initialised, so the generated passwords must outlive the containers.
# The monitoring layer is skipped when it was never applied: there is nothing to remove.
down: ## Remove the containers, keep volumes and passwords
	test ! -f monitoring/terraform.tfstate || $(MONITORING) init $(INIT_FLAGS)
	test ! -f monitoring/terraform.tfstate || $(MONITORING) apply $(APPLY_FLAGS) -var containers_enabled=false
	$(INFRA) init $(INIT_FLAGS)
	$(INFRA) apply $(APPLY_FLAGS) -var containers_enabled=false

# The bucket, roles and databases live inside the volumes: once those are gone the
# config state describes nothing, so it is removed instead of destroyed resource by
# resource. Removing the state files also removes the last copy of the passwords.
# The monitoring layer goes first, while the network it uses and the states it reads are
# still there. It is skipped when it was never applied, so `make destroy` also cleans up
# after a `make up` that failed halfway.
destroy: ## Remove containers, network, volumes and state: all data is lost
	test ! -f monitoring/terraform.tfstate || $(MONITORING) init $(INIT_FLAGS)
	test ! -f monitoring/terraform.tfstate || $(MONITORING) destroy $(APPLY_FLAGS)
	$(INFRA) init $(INIT_FLAGS)
	$(INFRA) destroy $(APPLY_FLAGS)
	rm -f infra/terraform.tfstate infra/terraform.tfstate.backup
	rm -f config/terraform.tfstate config/terraform.tfstate.backup
	rm -f monitoring/terraform.tfstate monitoring/terraform.tfstate.backup

status: ## Show the containers and volumes of the stack
	@docker ps -a --filter "name=^$(PROJECT)-" --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
	@docker volume ls --filter "name=^$(PROJECT)-" --format 'table {{.Name}}\t{{.Driver}}'

# A missing container must not hide the logs of the others: the pipeline calls this
# target exactly when something went wrong.
logs: ## Show the recent logs of all containers
	@status=0; for c in minio postgres prometheus postgres-exporter; do docker logs --tail 50 $(PROJECT)-$$c || status=1; done; exit $$status

credentials: ## Print endpoints, users and passwords in clear text
	@test -n "$$($(INFRA) output -raw project)" && test -n "$$($(CONFIG) output -raw bucket_name)" && test -n "$$($(MONITORING) output -raw prometheus_url)" || { echo "stack not deployed: run 'make up' first" >&2; exit 1; }
	@printf 'MinIO API      http://%s\n' "$$($(INFRA) output -raw minio_endpoint)"
	@printf 'MinIO console  %s\n' "$$($(INFRA) output -raw minio_console_url)"
	@printf '  root         %s / %s\n' "$$($(INFRA) output -raw minio_root_user)" "$$($(INFRA) output -raw minio_root_password)"
	@printf '  application  %s / %s  (bucket %s)\n' "$$($(CONFIG) output -raw minio_app_access_key)" "$$($(CONFIG) output -raw minio_app_secret_key)" "$$($(CONFIG) output -raw bucket_name)"
	@printf 'PostgreSQL     %s:%s\n' "$$($(INFRA) output -raw postgres_host)" "$$($(INFRA) output -raw postgres_port)"
	@printf '  superuser    %s / %s\n' "$$($(INFRA) output -raw postgres_superuser)" "$$($(INFRA) output -raw postgres_superuser_password)"
	@printf '  database %s: user %s / %s\n' "$$($(CONFIG) output -raw orchestrator_db_name)" "$$($(CONFIG) output -raw orchestrator_db_name)" "$$($(CONFIG) output -raw orchestrator_db_password)"
	@printf '  database %s: user %s / %s\n' "$$($(CONFIG) output -raw warehouse_db_name)" "$$($(CONFIG) output -raw warehouse_db_name)" "$$($(CONFIG) output -raw warehouse_db_password)"
	@printf 'Prometheus     %s\n' "$$($(MONITORING) output -raw prometheus_url)"

fmt: ## Rewrite the Terraform files in canonical format
	$(TERRAFORM) fmt -recursive

# trivy runs two scanners: misconfigurations in the Terraform code and secrets in any
# file. The secret scan is the check behind "no secrets in the repository". State files
# are skipped because they are local, git-ignored and full of generated passwords.
lint: ## Static checks, the same ones the pipeline runs
	$(TERRAFORM) fmt -check -recursive -diff
	$(INFRA) init $(INIT_FLAGS)
	$(INFRA) validate
	$(CONFIG) init $(INIT_FLAGS)
	$(CONFIG) validate
	$(MONITORING) init $(INIT_FLAGS)
	$(MONITORING) validate
	$(LINT_RUN) $(TFLINT_IMAGE) --recursive --config /src/.tflint.hcl
	$(LINT_RUN) $(TRIVY_IMAGE) fs --scanners misconfig,secret --exit-code 1 \
		--skip-dirs '**/.terraform' --skip-files '**/*.tfstate' --skip-files '**/*.tfstate.backup' .
	$(LINT_RUN) $(SHELLCHECK_IMAGE) --external-sources scripts/lib.sh scripts/verify.sh scripts/test-persistence.sh
	$(LINT_RUN) $(ACTIONLINT_IMAGE)
