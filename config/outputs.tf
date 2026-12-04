# Plain string outputs, one per value, so the scripts can read them with
# `terraform output -raw` and need no JSON parser on the host.

output "bucket_name" {
  description = "Name of the bucket."
  value       = minio_s3_bucket.data.bucket
}

output "minio_app_access_key" {
  description = "Access key of the application user."
  value       = minio_iam_user.app.name
}

output "minio_app_secret_key" {
  description = "Secret key of the application user."
  value       = random_password.minio_app.result
  sensitive   = true
}

output "orchestrator_db_name" {
  description = "Name of the orchestrator metadata database and of the role that owns it."
  value       = postgresql_database.db["orchestrator"].name
}

output "orchestrator_db_password" {
  description = "Password of the orchestrator role."
  value       = random_password.db["orchestrator"].result
  sensitive   = true
}

output "warehouse_db_name" {
  description = "Name of the destination database and of the role that owns it."
  value       = postgresql_database.db["warehouse"].name
}

output "warehouse_db_password" {
  description = "Password of the warehouse role."
  value       = random_password.db["warehouse"].result
  sensitive   = true
}

output "monitoring_db_user" {
  description = "Role the metrics exporter logs in with."
  value       = postgresql_role.monitoring.name
}

output "monitoring_db_password" {
  description = "Password of the monitoring role."
  value       = random_password.monitoring.result
  sensitive   = true
}
