data "aws_ecr_repository" "ci_sandbox" {
  name = "${var.project_name}/${var.environment}/ci-sandbox"
}

data "aws_kms_key" "image_signing" {
  key_id = "alias/fouads-platform-image-signing"
}
