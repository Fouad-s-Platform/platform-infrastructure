data "aws_iam_policy_document" "tekton_assume_role" {
  statement {
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }

    actions = [
      "sts:AssumeRole",
      "sts:TagSession"
    ]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/kubernetes-namespace"
      values   = ["platform-ci"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/kubernetes-service-account"
      values   = ["publish-runner"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/eks-cluster-arn"
      values   = [module.eks.cluster_arn]
    }
  }
}

resource "aws_iam_role" "tekton" {
  name               = "${module.eks.cluster_name}-tekton-role"
  assume_role_policy = data.aws_iam_policy_document.tekton_assume_role.json

  tags = {
    Name        = "${module.eks.cluster_name}-tekton-role"
    Project     = var.project_name
    Environment = var.environment
    ManagedBy   = "Terraform"
  }
}

data "aws_iam_policy_document" "tekton_ecr" {
  statement {
    sid    = "RegistryAuthentication"
    effect = "Allow"

    actions = [
      "ecr:GetAuthorizationToken"
    ]

    resources = ["*"]
  }

  statement {
    sid    = "RepositoryImageAccess"
    effect = "Allow"

    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "ecr:PutImage"
    ]

    resources = [data.aws_ecr_repository.ci_sandbox.arn]
  }
}

resource "aws_iam_role_policy" "tekton_ecr" {
  name   = "ecr-image-publishing"
  role   = aws_iam_role.tekton.name
  policy = data.aws_iam_policy_document.tekton_ecr.json
}

resource "aws_eks_pod_identity_association" "tekton" {
  cluster_name    = module.eks.cluster_name
  namespace       = "platform-ci"
  service_account = "publish-runner"
  role_arn        = aws_iam_role.tekton.arn

  depends_on = [
    aws_iam_role_policy.tekton_ecr
  ]
}
