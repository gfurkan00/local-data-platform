terraform {
  required_version = ">= 1.15.0"

  # Exact versions: together with the committed lock file, every run uses the same
  # provider binaries.
  required_providers {
    docker = {
      source  = "kreuzwerker/docker"
      version = "4.7.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "3.9.1"
    }
  }
}
