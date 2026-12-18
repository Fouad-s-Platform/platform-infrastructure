output "state_bucket_name" {
  description = "Terraform remote state bucket"
  value       = aws_s3_bucket.terraform_state.id
}

output "state_bucket_arn" {
  description = "Terraform remote state bucket ARN"
  value       = aws_s3_bucket.terraform_state.arn
}


output "ecr_repository_name" {
  description = "Name of the CI sandbox ECR repository"
  value       = module.ecr.repository_name
}

output "ecr_repository_arn" {
  description = "ARN of the CI sandbox ECR repository"
  value       = module.ecr.repository_arn
}

output "ecr_repository_url" {
  description = "URL of the CI sandbox ECR repository"
  value       = module.ecr.repository_url
}

output "ecr_registry_id" {
  description = "AWS account ID of the ECR registry"
  value       = module.ecr.registry_id
}

# KMS signing outputs

output "image_signing_key_arn" {
  description = "ARN of the container image signing key"
  value       = aws_kms_key.image_signing.arn
}

output "image_signing_key_id" {
  description = "ID of the container image signing key"
  value       = aws_kms_key.image_signing.key_id
}

output "image_signing_key_alias" {
  description = "Alias of the container image signing key"
  value       = aws_kms_alias.image_signing.name
}

output "platform_dns_zone_id" {
  description = "Route 53 public hosted zone ID"
  value       = aws_route53_zone.platform.zone_id
}

output "platform_dns_name_servers" {
  description = "Authoritative nameservers for domain delegation"
  value       = aws_route53_zone.platform.name_servers
}

output "platform_certificate_arn" {
  description = "ACM certificate ARN for public platform ingress"
  value       = aws_acm_certificate.platform.arn
}
