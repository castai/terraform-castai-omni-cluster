terraform {
  required_version = ">= 1.5"

  required_providers {
    oci = {
      source  = "oracle/oci"
      version = "~> 5.0"
    }
  }
}

# Uses the standard OCI SDK config file (~/.oci/config) by default.
# Set config_file_profile or the individual tenancy/user/fingerprint/key
# attributes here if you use a non-default profile.
provider "oci" {
  region = var.oci_region
}
