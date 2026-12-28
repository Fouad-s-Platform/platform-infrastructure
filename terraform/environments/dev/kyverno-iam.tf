data "aws_iam_policy_document" "kyverno_assume_role" {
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
      values   = ["platform-policy"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/kubernetes-service-account"
      values   = ["kyverno-admission-controller"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/eks-cluster-arn"
      values   = [module.eks.cluster_arn]
    }
  }
}

resource "aws_iam_role" "kyverno" {
  name               = "${module.eks.cluster_name}-kyverno-role"
  assume_role_policy = data.aws_iam_policy_document.kyverno_assume_role.json

  tags = {
    Name        = "${module.eks.cluster_name}-kyverno-role"
    Project     = var.project_name
    Environment = var.environment
    ManagedBy   = "Terraform"
  }
}

data "aws_iam_policy_document" "kyverno_ecr" {
  statement {
    sid    = "RegistryAuthentication"
    effect = "Allow"

    actions = [
      "ecr:GetAuthorizationToken"
    ]

    resources = ["*"]
  }

  statement {
    sid    = "ReadImagesAndSignatures"
    effect = "Allow"

    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer"
    ]

    resources = [
      data.aws_ecr_repository.ci_sandbox.arn
    ]
  }
}

resource "aws_iam_role_policy" "kyverno_ecr" {
  name   = "ecr-image-signature-verification"
  role   = aws_iam_role.kyverno.name
  policy = data.aws_iam_policy_document.kyverno_ecr.json
}

resource "aws_eks_pod_identity_association" "kyverno" {
  cluster_name    = module.eks.cluster_name
  namespace       = "platform-policy"
  service_account = "kyverno-admission-controller"
  role_arn        = aws_iam_role.kyverno.arn

  depends_on = [
    aws_iam_role_policy.kyverno_ecr
  ]
}
