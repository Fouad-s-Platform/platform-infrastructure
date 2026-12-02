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
