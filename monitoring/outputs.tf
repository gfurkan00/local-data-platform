output "prometheus_url" {
  description = "URL of the Prometheus web interface and API."
  value       = "http://${local.infra.bind_address}:${var.prometheus_port}"
}
