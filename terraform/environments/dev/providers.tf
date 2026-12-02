provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "Fouads-Platform"
      Environment = var.environment
      ManagedBy   = "Terraform"
    }
  }
}
