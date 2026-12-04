resource "minio_s3_bucket" "data" {
  bucket = var.bucket_name
  acl    = "private"

  # Terraform refuses to delete the bucket while it holds objects.
  force_destroy = false
}

# No special characters: the value travels through shell, URLs and config files.
resource "random_password" "minio_app" {
  length  = 32
  special = false
}

# Whoever loads data uses this user, never the root credentials.
resource "minio_iam_user" "app" {
  name   = var.minio_app_user
  secret = random_password.minio_app.result
}

# Least privilege: this bucket and nothing else.
resource "minio_iam_policy" "app" {
  name = "${var.minio_app_user}-${var.bucket_name}"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:GetBucketLocation", "s3:ListBucket"]
        Resource = ["arn:aws:s3:::${minio_s3_bucket.data.bucket}"]
      },
      {
        Effect   = "Allow"
        Action   = ["s3:DeleteObject", "s3:GetObject", "s3:PutObject"]
        Resource = ["arn:aws:s3:::${minio_s3_bucket.data.bucket}/*"]
      },
    ]
  })
}

resource "minio_iam_user_policy_attachment" "app" {
  user_name   = minio_iam_user.app.name
  policy_name = minio_iam_policy.app.name
}
