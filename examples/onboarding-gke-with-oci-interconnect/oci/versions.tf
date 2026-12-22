terraform {
  required_version = ">= 1.10"

  required_providers {
    castai = {
      source  = "castai/castai"
      version = ">= 9.24.0, < 10.0.0"
    }
    oci = {
      source  = "oracle/oci"
      version = ">= 5.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = ">= 4.0"
    }
  }
}

# Use the standard OCI SDK configuration or workload identity.
provider "oci" {
  region = var.oci_region
}

provider "oci" {
  alias  = "home"
  region = var.oci_home_region
}

provider "castai" {
  api_url   = var.castai_api_url
  api_token = var.castai_api_token
}
