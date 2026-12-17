variable "project_name" {
  description = "Name of the platform project"
  type        = string
}

variable "environment" {
  description = "Deployment environment"
  type        = string
}

variable "repository_name" {
  description = "Name of the ECR repository"
  type        = string
}

variable "max_image_count" {
  description = "Maximum number of application build images retained"
  type        = number
  default     = 10
}

variable "build_tag_prefix" {
  description = "Image tag prefix targeted by the build retention policy"
  type        = string
  default     = "build-"

  validation {
    condition     = length(trimspace(var.build_tag_prefix)) > 0
    error_message = "The build tag prefix must not be empty."
  }
}
