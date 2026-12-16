data "aws_iam_policy_document" "tekton_signing_assume_role" {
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
      values   = ["sign-runner"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/eks-cluster-arn"
      values   = [module.eks.cluster_arn]
    }
  }
}

resource "aws_iam_role" "tekton_signing" {
  name               = "${module.eks.cluster_name}-tekton-signing-role"
  assume_role_policy = data.aws_iam_policy_document.tekton_signing_assume_role.json
}


data "aws_iam_policy_document" "tekton_signing" {
  statement {
    sid    = "UseImageSigningKey"
    effect = "Allow"

    actions = [
      "kms:Sign",
      "kms:GetPublicKey",
      "kms:DescribeKey"
    ]

    resources = [
      data.aws_kms_key.image_signing.arn
    ]
  }

  statement {
    sid    = "AuthenticateToECR"
    effect = "Allow"

    actions = [
      "ecr:GetAuthorizationToken"
    ]

    resources = ["*"]
  }

  statement {
    sid    = "PublishSigningArtifacts"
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

    resources = [
      data.aws_ecr_repository.ci_sandbox.arn
    ]
  }
}

resource "aws_iam_role_policy" "tekton_signing" {
  name   = "image-and-attestation-signing"
  role   = aws_iam_role.tekton_signing.id
  policy = data.aws_iam_policy_document.tekton_signing.json
}

resource "aws_eks_pod_identity_association" "tekton_signing" {
  cluster_name    = module.eks.cluster_name
  namespace       = "platform-ci"
  service_account = "sign-runner"
  role_arn        = aws_iam_role.tekton_signing.arn
}
