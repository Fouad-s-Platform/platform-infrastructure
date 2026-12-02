variable "aws_region" {
  description = "AWS region for the development environment"
  type        = string
  default     = "eu-north-1"
}

variable "environment" {
  description = "Deployment environment"
  type        = string
  default     = "dev"
}

variable "project_name" {
  description = "Platform project name"
  type        = string
  default     = "fouads-platform"
}

variable "availability_zones" {
  description = "Availability Zones for the development VPC"
  type        = list(string)
  default     = ["eu-north-1a", "eu-north-1b"]
}

variable "admin_ip_cidr" {
  description = "Public IP CIDR allowed to access the EKS API endpoint"
  type        = string

  validation {
    condition     = can(cidrhost(var.admin_ip_cidr, 0)) && endswith(var.admin_ip_cidr, "/32")
    error_message = "admin_ip_cidr must be a valid IPv4 /32 CIDR, for example 203.0.113.10/32."
  }
}