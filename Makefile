# Single entry point for the stack, used the same way by a person and by the pipeline.
# Run `make` or `make help` for the list of targets.

.DEFAULT_GOAL := help

TERRAFORM ?= terraform
export TF_IN_AUTOMATION := 1

INFRA := $(TERRAFORM) -chdir=infra
CONFIG := $(TERRAFORM) -chdir=config

# -lockfile=readonly: a provider that does not match the committed lock file is an
# error, not a silent upgrade.
INIT_FLAGS := -input=false -lockfile=readonly
APPLY_FLAGS := -input=false -auto-approve

# Name prefix of the Docker objects, read from the state so it follows var.project.
PROJECT = $(shell $(INFRA) output -raw project 2>/dev/null || echo ldp)

.PHONY: help up plan verify test-persistence down destroy status credentials

help: ## List the available targets
	@awk 'BEGIN {FS = ":.*## "} /^[a-z-]+:.*## / {printf "  %-18s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

# Two applies in sequence: the MinIO and PostgreSQL providers used by config/ need the
# servers created by infra/ to be already listening.
up: ## Deploy the stack: containers first, then bucket, users and databases
	$(INFRA) init $(INIT_FLAGS)
	$(INFRA) apply $(APPLY_FLAGS)
	$(CONFIG) init $(INIT_FLAGS)
	$(CONFIG) apply $(APPLY_FLAGS)

# -detailed-exitcode makes `terraform plan` exit with 2 when something would change:
# right after `make up` this must not happen, which is the test for idempotency.
plan: ## Fail if anything would change: after `make up` nothing must
	$(INFRA) init $(INIT_FLAGS)
	$(INFRA) plan -input=false -detailed-exitcode
	$(CONFIG) init $(INIT_FLAGS)
	$(CONFIG) plan -input=false -detailed-exitcode

verify: ## Check ports, bucket access, database logins and isolation
	@scripts/verify.sh

test-persistence: ## Write a marker, run down and up, check the marker survived
	@MAKE="$(MAKE)" scripts/test-persistence.sh

# Not `terraform destroy`: the PostgreSQL superuser password is fixed when the volume is
# first initialised, so the generated passwords must outlive the containers.
down: ## Remove the containers, keep volumes and passwords
	$(INFRA) init $(INIT_FLAGS)
	$(INFRA) apply $(APPLY_FLAGS) -var containers_enabled=false

# The bucket, roles and databases live inside the volumes: once those are gone the
# config state describes nothing, so it is removed instead of destroyed resource by
# resource. Removing the state files also removes the last copy of the passwords.
destroy: ## Remove containers, network, volumes and state: all data is lost
	$(INFRA) init $(INIT_FLAGS)
	$(INFRA) destroy $(APPLY_FLAGS)
	rm -f infra/terraform.tfstate infra/terraform.tfstate.backup
	rm -f config/terraform.tfstate config/terraform.tfstate.backup

status: ## Show the containers and volumes of the stack
	@docker ps -a --filter "name=^$(PROJECT)-" --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
	@docker volume ls --filter "name=^$(PROJECT)-" --format 'table {{.Name}}\t{{.Driver}}'

credentials: ## Print endpoints, users and passwords in clear text
	@printf 'MinIO API      http://%s\n' "$$($(INFRA) output -raw minio_endpoint)"
	@printf 'MinIO console  %s\n' "$$($(INFRA) output -raw minio_console_url)"
	@printf '  root         %s / %s\n' "$$($(INFRA) output -raw minio_root_user)" "$$($(INFRA) output -raw minio_root_password)"
	@printf '  application  %s / %s  (bucket %s)\n' "$$($(CONFIG) output -raw minio_app_access_key)" "$$($(CONFIG) output -raw minio_app_secret_key)" "$$($(CONFIG) output -raw bucket_name)"
	@printf 'PostgreSQL     %s:%s\n' "$$($(INFRA) output -raw postgres_host)" "$$($(INFRA) output -raw postgres_port)"
	@printf '  superuser    %s / %s\n' "$$($(INFRA) output -raw postgres_superuser)" "$$($(INFRA) output -raw postgres_superuser_password)"
	@printf '  database %s: user %s / %s\n' "$$($(CONFIG) output -raw orchestrator_db_name)" "$$($(CONFIG) output -raw orchestrator_db_name)" "$$($(CONFIG) output -raw orchestrator_db_password)"
	@printf '  database %s: user %s / %s\n' "$$($(CONFIG) output -raw warehouse_db_name)" "$$($(CONFIG) output -raw warehouse_db_name)" "$$($(CONFIG) output -raw warehouse_db_password)"
