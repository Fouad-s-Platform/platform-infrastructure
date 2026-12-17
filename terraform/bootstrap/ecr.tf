module "ecr" {
  source = "../modules/ecr"

  project_name     = "fouads-platform"
  environment      = "dev"
  repository_name  = "fouads-platform/dev/ci-sandbox"
  max_image_count  = 10
  build_tag_prefix = "build-"
}
