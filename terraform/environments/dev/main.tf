
module "networking" {
  source = "../../modules/networking"

  project_name       = var.project_name
  environment        = var.environment
  vpc_cidr           = "10.0.0.0/16"
  availability_zones = var.availability_zones

  public_subnet_cidrs = [
    "10.0.1.0/24",
    "10.0.2.0/24"
  ]

  private_subnet_cidrs = [
    "10.0.11.0/24",
    "10.0.12.0/24"
  ]
}

module "eks" {
  source = "../../modules/eks"

  project_name       = var.project_name
  environment        = var.environment
  cluster_name       = "${var.project_name}-${var.environment}"
  kubernetes_version = "1.36"

  private_subnet_ids = module.networking.private_subnet_ids

  node_instance_types = ["m7i-flex.large"]

  node_min_size     = 3
  node_desired_size = 3
  node_max_size     = 3

  cluster_endpoint_public_access       = true
  cluster_endpoint_public_access_cidrs = [var.admin_ip_cidr]

}

module "ecr" {
  source = "../../modules/ecr"

  project_name    = var.project_name
  environment     = var.environment
  repository_name = "${var.project_name}/${var.environment}/ci-sandbox"
  max_image_count = 10
}