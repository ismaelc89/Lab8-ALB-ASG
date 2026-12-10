terraform {
  # Keep local runs and GitHub Actions on a compatible Terraform CLI version.
  required_version = ">= 1.5.0"

  # AWS provider configuration is shared by all modules in this root configuration.
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Store state centrally so local Terraform and GitHub Actions use the same state.
  # S3 lock files prevent two Terraform operations from changing that state at once.
  backend "s3" {
    bucket       = "terraform-s3-bucket-518808041266-us-east-1-an"
    key          = "terraform_lab8_packer/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
  }
}

# All resources in this project are provisioned in Northern Virginia.
provider "aws" {
  region = "us-east-1"
}
