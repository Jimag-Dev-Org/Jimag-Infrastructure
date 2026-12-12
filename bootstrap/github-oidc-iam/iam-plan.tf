# Plan role: assumable from pull requests, holds no write access.
#
# This is the role a pull request from a public repository can reach, so it gets
# read-only AWS access plus the narrowest possible state access. It can read
# state and take the state lock; it cannot alter state.

resource "aws_iam_role" "tf_plan" {
  name                 = local.role_name_plan
  description          = "Terraform plan from ${var.infra_repo}. Read-only."
  assume_role_policy   = data.aws_iam_policy_document.github_assume_role["plan"].json
  max_session_duration = 3600
}

# AWS-managed ReadOnlyAccess covers every Describe/List/Get that plan needs to
# refresh state. It deliberately excludes secretsmanager:GetSecretValue, and
# ci_guardrails denies that outright regardless.
resource "aws_iam_role_policy_attachment" "tf_plan_readonly" {
  role       = aws_iam_role.tf_plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

resource "aws_iam_role_policy_attachment" "tf_plan_guardrails" {
  role       = aws_iam_role.tf_plan.name
  policy_arn = aws_iam_policy.ci_guardrails.arn
}

data "aws_iam_policy_document" "tf_plan_state" {
  statement {
    sid       = "ReadStateBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket", "s3:GetBucketVersioning"]
    resources = [local.state_bucket_arn]
  }

  statement {
    sid       = "ReadStateObjects"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:GetObjectVersion"]
    resources = ["${local.state_bucket_arn}/*"]
  }

  # With use_lockfile, terraform plan takes the lock by writing <key>.tflock.
  # Scoping write to that suffix lets plan lock correctly without ever being
  # able to write a .tfstate object. The alternative -- running plan with
  # -lock=false -- risks reading state mid-write.
  statement {
    sid       = "TakeAndReleaseStateLock"
    effect    = "Allow"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${local.state_bucket_arn}/*.tflock"]
  }
}

resource "aws_iam_role_policy" "tf_plan_state" {
  name   = "${local.prefix}-tf-plan-state"
  role   = aws_iam_role.tf_plan.id
  policy = data.aws_iam_policy_document.tf_plan_state.json
}
