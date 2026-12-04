variable "bucket_name" {
  description = "Bucket the data pipeline writes to. The assignment requires it to be called data-bucket."
  type        = string
  default     = "data-bucket"
}

variable "minio_app_user" {
  description = "MinIO user for whoever loads data: it can only read and write the bucket. Its name is also its access key."
  type        = string
  default     = "pipeline"
}

variable "orchestrator_db_name" {
  description = "Database for the orchestrator's metadata. A role with the same name owns it."
  type        = string
  default     = "orchestrator"
}

variable "warehouse_db_name" {
  description = "Destination database for the data. A role with the same name owns it."
  type        = string
  default     = "warehouse"
}
