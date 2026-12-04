# Read by config/ and monitoring/ through terraform_remote_state and by the scripts
# through `terraform output`. None of them depends on the containers, so they stay
# available after `make down`.

output "project" {
  description = "Prefix of the Docker object names."
  value       = var.project
}

output "bind_address" {
  description = "Host address the ports are published on."
  value       = var.bind_address
}

output "network_name" {
  description = "Name of the Docker network the containers are attached to."
  value       = docker_network.this.name
}

output "minio_container_name" {
  description = "Name of the MinIO container."
  value       = "${var.project}-minio"
}

output "postgres_container_name" {
  description = "Name of the PostgreSQL container."
  value       = "${var.project}-postgres"
}

output "minio_endpoint" {
  description = "MinIO S3 API as host:port, reachable from the host."
  value       = "${var.bind_address}:${var.minio_api_port}"
}

output "minio_console_url" {
  description = "URL of the MinIO web console."
  value       = "http://${var.bind_address}:${var.minio_console_port}"
}

output "minio_root_user" {
  description = "MinIO root user."
  value       = var.minio_root_user
}

output "minio_root_password" {
  description = "MinIO root password."
  value       = random_password.minio_root.result
  sensitive   = true
}

output "postgres_host" {
  description = "Host address PostgreSQL is published on."
  value       = var.bind_address
}

output "postgres_port" {
  description = "Host port PostgreSQL is published on."
  value       = var.postgres_port
}

output "postgres_image" {
  description = "PostgreSQL image, reused by the scripts as a psql client."
  value       = var.postgres_image
}

output "postgres_superuser" {
  description = "PostgreSQL superuser."
  value       = var.postgres_superuser
}

output "postgres_superuser_password" {
  description = "PostgreSQL superuser password."
  value       = random_password.postgres_superuser.result
  sensitive   = true
}
