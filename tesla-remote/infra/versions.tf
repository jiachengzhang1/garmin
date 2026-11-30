terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # State lives in the shared, encrypted, versioned S3 bucket made by
  # platform/aws/bootstrap:  terraform init -backend-config=../../platform/aws/backend.hcl
  backend "s3" {
    key          = "tesla-remote/terraform.tfstate"
    encrypt      = true
    use_lockfile = true # S3-native lock so two runs can't clash
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = { Project = "tesla-remote", ManagedBy = "terraform" }
  }
}
