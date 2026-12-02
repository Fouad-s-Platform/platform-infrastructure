variable "aws_region" {
  description = "AWS region for Terraform state infrastructure"
  type        = string
  default     = "eu-north-1"
}

variable "state_bucket_name" {
  description = "Globally unique S3 bucket name"
  type        = string
}
