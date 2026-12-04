variable "containers_enabled" {
  description = "Set to false to remove the containers while keeping the metrics volume. Used by `make down`."
  type        = bool
  default     = true
}

variable "prometheus_image" {
  description = "Prometheus image, pinned by tag and digest."
  type        = string
  default     = "prom/prometheus:v3.16.0@sha256:e04987641b57704f408e31f6373ba4138ecf27cb4a165d24aabb6c38fddd0f06"
}

variable "postgres_exporter_image" {
  description = "Image of the exporter that turns PostgreSQL statistics into Prometheus metrics, pinned by tag and digest."
  type        = string
  default     = "quay.io/prometheuscommunity/postgres-exporter:v0.21.1@sha256:a88794758ad461c75f3825b51cde4bde730bdff04b3b24d00efe14217e41f615"
}

variable "prometheus_port" {
  description = "Host port for the Prometheus web interface and API."
  type        = number
  default     = 9090
}
