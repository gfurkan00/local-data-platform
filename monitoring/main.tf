# Third layer, applied after infra/ and config/: the PostgreSQL exporter logs in with a
# role that config/ creates, and config/ in turn needs the containers of infra/.

provider "docker" {}

# Network, name prefix and bind address come from the infra state; the credentials of
# the monitoring role come from the config state.
data "terraform_remote_state" "infra" {
  backend = "local"

  config = {
    path = "${path.module}/../infra/terraform.tfstate"
  }
}

data "terraform_remote_state" "config" {
  backend = "local"

  config = {
    path = "${path.module}/../config/terraform.tfstate"
  }
}

locals {
  infra  = data.terraform_remote_state.infra.outputs
  config = data.terraform_remote_state.config.outputs

  # A value read from another state loses its "sensitive" mark: without marking it
  # again here, Terraform would print the password in the plan.
  monitoring_db_password = sensitive(local.config.monitoring_db_password)
}
