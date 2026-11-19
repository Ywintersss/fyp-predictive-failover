# Root `cluster` (brief P5-S1 4.6): NAT gateway, EKS cluster, add-ons and the
# five node groups. One per session: built by eks-up.sh, destroyed by eks-down.sh.
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.73"
    }
  }

  # Settings from env/lab.s3.tfbackend; bucket and key are passed by the
  # scripts (brief Section 8 correction 1).
  backend "s3" {}
}

provider "aws" {
  region              = var.region
  profile             = var.aws_profile
  allowed_account_ids = [var.lab_account_id]

  default_tags {
    tags = {
      Project   = "fyp"
      ManagedBy = "terraform"
      Layer     = "cluster"
    }
  }
}
