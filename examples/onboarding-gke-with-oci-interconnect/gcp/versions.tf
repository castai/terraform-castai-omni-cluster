terraform {
  required_version = ">= 1.5"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
  }
}

# Authenticate with Application Default Credentials before applying:
#   gcloud auth application-default login
# (or set GOOGLE_CREDENTIALS to a service account key JSON)
provider "google" {
  project = var.gcp_project
  region  = var.gcp_region
}
