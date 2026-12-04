resource "docker_image" "prometheus" {
  name = var.prometheus_image

  # Same reason as the other images: a shared cache, not data of this stack.
  keep_locally = true
}

# The collected metrics outlive the container, like the data of MinIO and PostgreSQL.
resource "docker_volume" "prometheus" {
  name = "${local.infra.project}-prometheus-data"
}

resource "docker_container" "prometheus" {
  count = var.containers_enabled ? 1 : 0

  name    = "${local.infra.project}-prometheus"
  image   = docker_image.prometheus.image_id
  restart = "unless-stopped"

  # Stop the server before removing the container, so it can close its data files.
  destroy_grace_seconds = 30

  # The configuration is a file of this repository copied into the container: changing
  # it recreates the container on the next `make up`.
  upload {
    content = file("${path.module}/prometheus.yml")
    file    = "/etc/prometheus/prometheus.yml"
  }

  networks_advanced {
    name    = local.infra.network_name
    aliases = ["prometheus"]
  }

  volumes {
    volume_name    = docker_volume.prometheus.name
    container_path = "/prometheus"
  }

  ports {
    internal = 9090
    external = var.prometheus_port
    ip       = local.infra.bind_address
  }

  # `wget` ships in the image; curl does not.
  healthcheck {
    test     = ["CMD", "wget", "--quiet", "--spider", "http://localhost:9090/-/ready"]
    interval = "2s"
    timeout  = "3s"
    retries  = 30
  }

  # The apply returns only when Prometheus is ready, so `make verify` can query it
  # right after `make up`.
  wait         = true
  wait_timeout = 120
}
