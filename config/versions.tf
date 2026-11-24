terraform {
  required_version = ">= 1.15.0"

  # Exact versions: together with the committed lock file, every run uses the same
  # provider binaries.
  required_providers {
    minio = {
      source  = "aminueza/minio"
      version = "3.47.0"
    }
    postgresql = {
      source  = "cyrilgdn/postgresql"
      version = "1.27.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "3.9.1"
    }
  }
}
