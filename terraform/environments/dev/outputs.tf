output "vpc_id" {
  description = "Development VPC ID"
  value       = module.networking.vpc_id
}

output "public_subnet_ids" {
  description = "Development public subnet IDs"
  value       = module.networking.public_subnet_ids
}

output "private_subnet_ids" {
  description = "Development private subnet IDs"
  value       = module.networking.private_subnet_ids
}

output "nat_gateway_id" {
  description = "Development NAT Gateway ID"
  value       = module.networking.nat_gateway_id
}

# ECR outputs

output "ecr_repository_name" {
  description = "Name of the CI sandbox ECR repository"
  value       = data.aws_ecr_repository.ci_sandbox.name
}

output "ecr_repository_arn" {
  description = "ARN of the CI sandbox ECR repository"
  value       = data.aws_ecr_repository.ci_sandbox.arn
}

output "ecr_repository_url" {
  description = "URL of the CI sandbox ECR repository"
  value       = data.aws_ecr_repository.ci_sandbox.repository_url
}

output "ecr_registry_id" {
  description = "AWS account ID of the ECR registry"
  value       = data.aws_ecr_repository.ci_sandbox.registry_id
}

# Tekton workload identity outputs

output "tekton_iam_role_arn" {
  description = "ARN of the Tekton workload IAM role"
  value       = aws_iam_role.tekton.arn
}

output "tekton_pod_identity_association_id" {
  description = "ID of the Tekton Pod Identity association"
  value       = aws_eks_pod_identity_association.tekton.association_id
}
