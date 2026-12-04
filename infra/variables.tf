variable "project" {
  description = "Prefix for the names of the network, volumes and containers."
  type        = string
  default     = "ldp"
}

variable "containers_enabled" {
  description = "Set to false to remove the containers while keeping volumes and passwords. Used by `make down`."
  type        = bool
  default     = true
}

variable "bind_address" {
  description = "Host address the ports are published on. Loopback keeps the stack off the machine's network."
  type        = string
  default     = "127.0.0.1"
}

variable "minio_image" {
  description = "MinIO image, pinned by digest. Default: Chainguard build of MinIO RELEASE.2026-11-23T00-10-37Z. The official minio/minio images are no longer on Docker Hub; see the README for the alternatives that were tested."
  type        = string
  default     = "cgr.dev/chainguard/minio@sha256:f2e56aceb4d38ad9b05c901270946e2353b19f86ba4396f25cf75b15b455b38c"
}

variable "postgres_image" {
  description = "PostgreSQL image, pinned by tag and digest. From version 18 the official image stores data under /var/lib/postgresql: changing major version means changing the volume mount in postgres.tf."
  type        = string
  default     = "postgres:17.12@sha256:87c8b42f423b45d5247e6aa8fdb2e7762fec164c68a50fe3eb07e7bfcaf4dbcf"
}

variable "minio_api_port" {
  description = "Host port of the MinIO S3 API."
  type        = number
  default     = 9000
}

variable "minio_console_port" {
  description = "Host port of the MinIO web console."
  type        = number
  default     = 9001
}

variable "postgres_port" {
  description = "Host port of PostgreSQL."
  type        = number
  default     = 5432
}

variable "minio_root_user" {
  description = "Name of the MinIO root user. Its password is generated."
  type        = string
  default     = "ldpadmin"
}

variable "postgres_superuser" {
  description = "Name of the PostgreSQL superuser. Its password is generated."
  type        = string
  default     = "postgres"
}
