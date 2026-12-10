terraform {
  required_version = ">= 1.9"

  required_providers {
    aws = {
      source                = "hashicorp/aws"
      version               = ">= 6.23.0, < 7.0.0"
      configuration_aliases = [aws.main, aws.edge]
    }
    castai = {
      source  = "castai/castai"
      version = "~> 9.27.0"
    }
  }
}
