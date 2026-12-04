resource "docker_image" "minio" {
  name = var.minio_image

  # Images are a cache shared with other projects, not data of this stack:
  # `terraform destroy` leaves them in place.
  keep_locally = true
}

resource "docker_volume" "minio" {
  name = "${var.project}-minio-data"
}

# No special characters: the value travels through shell, URLs and config files.
# 32 alphanumeric characters are about 190 bits of entropy.
resource "random_password" "minio_root" {
  length  = 32
  special = false
}

resource "docker_container" "minio" {
  count = var.containers_enabled ? 1 : 0

  name    = "${var.project}-minio"
  image   = docker_image.minio.image_id
  command = ["server", "/data", "--console-address", ":9001"]

  # Comes back by itself after a reboot of the host or of the Docker daemon.
  restart = "unless-stopped"

  # Stop the server before removing the container, so writes in flight can complete.
  destroy_grace_seconds = 30

  env = [
    "MINIO_ROOT_USER=${var.minio_root_user}",
    "MINIO_ROOT_PASSWORD=${random_password.minio_root.result}",
    # Lets Prometheus read the metrics without a token. By default MinIO wants one
    # generated with admin credentials. The metrics hold no object data, and the port
    # is published on var.bind_address, the loopback interface by default.
    "MINIO_PROMETHEUS_AUTH_TYPE=public",
  ]

  networks_advanced {
    name    = docker_network.this.name
    aliases = ["minio"]
  }

  volumes {
    volume_name    = docker_volume.minio.name
    container_path = "/data"
  }

  ports {
    internal = 9000
    external = var.minio_api_port
    ip       = var.bind_address
  }

  ports {
    internal = 9001
    external = var.minio_console_port
    ip       = var.bind_address
  }

  # `mc` ships in the image; curl does not.
  healthcheck {
    test     = ["CMD", "mc", "ready", "local"]
    interval = "2s"
    timeout  = "3s"
    retries  = 30
  }

  # The apply returns only when the server answers, so the config layer can connect
  # right away without sleeps or retries.
  wait         = true
  wait_timeout = 120
}
