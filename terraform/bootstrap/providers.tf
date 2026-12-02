provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = "Fouads-Platform"
      ManagedBy = "Terraform"
      Component = "Terraform-Bootstrap"
    }
  }
}
