# This layer is separate from infra/ because Terraform configures providers before it
# creates any resource: the MinIO and PostgreSQL providers below need servers that are
# already listening, so the containers cannot be created in the same apply.

# Endpoints and admin credentials come straight from the infra state, so this layer can
# be planned on its own and nothing has to be passed on the command line.
data "terraform_remote_state" "infra" {
  backend = "local"

  config = {
    path = "${path.module}/../infra/terraform.tfstate"
  }
}

locals {
  infra = data.terraform_remote_state.infra.outputs
}

# Plain HTTP and no TLS for PostgreSQL: all traffic stays on the loopback interface.
# Listed among the known limits in the README.
provider "minio" {
  minio_server   = local.infra.minio_endpoint
  minio_user     = local.infra.minio_root_user
  minio_password = local.infra.minio_root_password
  minio_ssl      = false
}

provider "postgresql" {
  host            = local.infra.postgres_host
  port            = local.infra.postgres_port
  username        = local.infra.postgres_superuser
  password        = local.infra.postgres_superuser_password
  sslmode         = "disable"
  superuser       = true
  connect_timeout = 15
}
