resource "docker_image" "postgres_exporter" {
  name = var.postgres_exporter_image

  # Same reason as the other images: a shared cache, not data of this stack.
  keep_locally = true
}

# No published port: only Prometheus reads the exporter, over the project network.
# No healthcheck either: `make verify` asks Prometheus whether the exporter reaches
# PostgreSQL.
resource "docker_container" "postgres_exporter" {
  count = var.containers_enabled ? 1 : 0

  name    = "${local.infra.project}-postgres-exporter"
  image   = docker_image.postgres_exporter.image_id
  restart = "unless-stopped"

  # The exporter connects to the built-in `postgres` database and reads the server-wide
  # statistics from there: activity, size and locks of every database. It does not
  # collect the table statistics of the application databases, because the monitoring
  # role cannot enter them.
  # User and password are read from files: the exporter logs a deprecation warning when
  # they come from environment variables, and a file does not show up in `docker inspect`.
  command = [
    "--datasource.uri=postgres:5432/postgres?sslmode=disable",
    "--datasource.user-file=/etc/postgres-exporter/user",
    "--datasource.pass-file=/etc/postgres-exporter/password",
  ]

  upload {
    content = local.config.monitoring_db_user
    file    = "/etc/postgres-exporter/user"
  }

  upload {
    content = local.monitoring_db_password
    file    = "/etc/postgres-exporter/password"
  }

  networks_advanced {
    name    = local.infra.network_name
    aliases = ["postgres-exporter"]
  }
}
