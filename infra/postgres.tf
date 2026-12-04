resource "docker_image" "postgres" {
  name = var.postgres_image

  # Same reason as the MinIO image: a shared cache, not data of this stack.
  keep_locally = true
}

resource "docker_volume" "postgres" {
  name = "${var.project}-postgres-data"
}

# PostgreSQL stores this password in the data directory the first time the volume is
# initialised and ignores POSTGRES_PASSWORD afterwards. It must therefore live as long
# as the volume: this is why `make down` does not destroy this resource.
resource "random_password" "postgres_superuser" {
  length  = 32
  special = false
}

resource "docker_container" "postgres" {
  count = var.containers_enabled ? 1 : 0

  name    = "${var.project}-postgres"
  image   = docker_image.postgres.image_id
  restart = "unless-stopped"

  # Stop the server before removing the container. Without this the provider kills it
  # and PostgreSQL has to run crash recovery on the next start.
  destroy_grace_seconds = 30

  env = [
    "POSTGRES_USER=${var.postgres_superuser}",
    "POSTGRES_PASSWORD=${random_password.postgres_superuser.result}",
  ]

  networks_advanced {
    name    = docker_network.this.name
    aliases = ["postgres"]
  }

  volumes {
    volume_name    = docker_volume.postgres.name
    container_path = "/var/lib/postgresql/data"
  }

  ports {
    internal = 5432
    external = var.postgres_port
    ip       = var.bind_address
  }

  # Over TCP on purpose. On first start the image runs a temporary server that listens
  # only on the Unix socket while it initialises the data directory: a socket check
  # would report "healthy" before the real server is up.
  healthcheck {
    test     = ["CMD-SHELL", "pg_isready -h 127.0.0.1 -U ${var.postgres_superuser} -d postgres"]
    interval = "2s"
    timeout  = "3s"
    retries  = 30
  }

  wait         = true
  wait_timeout = 120
}
