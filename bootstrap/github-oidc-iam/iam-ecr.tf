# ECR push role for the application repositories.
#
# inventory-svc and car-website-frontend previously shared the Terraform role,
# which gave a CI job that only needed "docker push" the ability to delete the
# EKS cluster. They now get exactly image push, scoped by repository name.

resource "aws_iam_role" "ecr_push" {
  name                 = local.role_name_ecr
  description          = "Image build and push for application repositories. No Terraform access."
  assume_role_policy   = data.aws_iam_policy_document.github_assume_role["ecr"].json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "ecr_push_guardrails" {
  role       = aws_iam_role.ecr_push.name
  policy_arn = aws_iam_policy.ci_guardrails.arn
}

data "aws_iam_policy_document" "ecr_push" {
  # GetAuthorizationToken has no resource form: the token is account-scoped and
  # the API rejects any resource other than "*". Push itself is scoped below.
  statement {
    sid       = "EcrLogin"
    effect    = "Allow"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid    = "PushToPlatformRepositories"
    effect = "Allow"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:CompleteLayerUpload",
      "ecr:InitiateLayerUpload",
      "ecr:PutImage",
      "ecr:UploadLayerPart",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
      "ecr:DescribeImages",
      "ecr:DescribeRepositories",
    ]
    resources = [
      for r in var.allowed_regions :
      "arn:aws:ecr:${r}:${local.account_id}:repository/${local.prefix}-*"
    ]
  }
}

resource "aws_iam_role_policy" "ecr_push" {
  name   = "${local.prefix}-ecr-push"
  role   = aws_iam_role.ecr_push.id
  policy = data.aws_iam_policy_document.ecr_push.json
}
