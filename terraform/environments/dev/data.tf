data "aws_ecr_repository" "ci_sandbox" {
  name = "${var.project_name}/${var.environment}/ci-sandbox"
}
