# GitHub Actions -> AWS with OpenID Connect: no long-lived access keys anywhere.
#
# Separate from bootstrap on purpose. Accounts made with the new AWS sign-up
# (projects) block iam:*Provider* through an AWS-managed SCP on both the free
# and paid plans, so this stack only applies after advanced features are
# activated, or on an account made with the advanced sign-up.
#
# How it works: a job with `permissions: id-token: write` can ask GitHub for a
# short-lived JWT. aws-actions/configure-aws-credentials hands it to STS
# AssumeRoleWithWebIdentity. STS checks the signature against GitHub's
# published keys, checks the trust policy conditions below (aud and sub),
# and returns temporary credentials that expire within an hour.

locals {
  account_id  = data.aws_caller_identity.current.account_id
  partition   = data.aws_partition.current.partition
  issuer_host = "token.actions.githubusercontent.com"

  # The sub claim GitHub puts in the token, depending on the trigger:
  #   repo:<owner>/<repo>:ref:refs/heads/<branch>     push to a branch
  #   repo:<owner>/<repo>:pull_request                pull request
  #   repo:<owner>/<repo>:environment:<name>          job with `environment:`
  sub_any    = "repo:${var.github_repo}:*"
  sub_deploy = "repo:${var.github_repo}:environment:${var.deploy_environment}"

  boundary_name = "${var.workload_prefix}-workload-boundary"
}

# No thumbprint_list: AWS validates GitHub's certificate against its own
# trusted root CAs, so thumbprints are optional for this issuer.
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://${local.issuer_host}"
  client_id_list = ["sts.amazonaws.com"]
}

# ---------------------------------------------------------------------------
# Plan role: read-only, usable by any workflow in the repo (PRs included).
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "trust_plan" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.issuer_host}:aud"
      values   = ["sts.amazonaws.com"]
    }

    # StringLike because of the * wildcard. Without a sub condition, ANY
    # GitHub repository in the world could assume this role. Never leave it out.
    condition {
      test     = "StringLike"
      variable = "${local.issuer_host}:sub"
      values   = [local.sub_any]
    }
  }
}

resource "aws_iam_role" "ci_plan" {
  name                 = "github-ci-triengine-plan"
  description          = "Assumed by GitHub Actions (any branch or PR) to run terraform plan."
  assume_role_policy   = data.aws_iam_policy_document.trust_plan.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "ci_plan_readonly" {
  role       = aws_iam_role.ci_plan.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/ReadOnlyAccess"
}

# ReadOnlyAccess already lets plan read state. S3-native locking also needs
# to write and delete a small <key>.tflock object next to the state file.
data "aws_iam_policy_document" "ci_plan_state_lock" {
  statement {
    sid       = "StateLockFile"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["arn:${local.partition}:s3:::${var.state_bucket}/*.tflock"]
  }
}

resource "aws_iam_role_policy" "ci_plan_state_lock" {
  name   = "terraform-state-lock"
  role   = aws_iam_role.ci_plan.id
  policy = data.aws_iam_policy_document.ci_plan_state_lock.json
}

# ---------------------------------------------------------------------------
# Apply role: only jobs running in the protected deploy environment.
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "trust_apply" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.issuer_host}:aud"
      values   = ["sts.amazonaws.com"]
    }

    # Exact match on the environment. In GitHub, restrict the environment's
    # deployment branches to main, so only main can run jobs in it.
    condition {
      test     = "StringEquals"
      variable = "${local.issuer_host}:sub"
      values   = [local.sub_deploy]
    }
  }
}

resource "aws_iam_role" "ci_apply" {
  name                 = "github-ci-triengine-apply"
  description          = "Assumed by GitHub Actions in the production environment to run terraform apply."
  assume_role_policy   = data.aws_iam_policy_document.trust_apply.json
  max_session_duration = 3600
}

# PowerUserAccess = everything except IAM, Organizations and Account
# management. TriEngine still needs IAM roles for its Lambdas, so IAM rights
# are added below in a fenced-off way.
resource "aws_iam_role_policy_attachment" "ci_apply_poweruser" {
  role       = aws_iam_role.ci_apply.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/PowerUserAccess"
}

# Permissions boundary: the MAXIMUM permissions any role created by CI can
# ever have, whatever policies get attached to it. Without this, a CI role
# that can create roles could create an admin role and escalate itself.
data "aws_iam_policy_document" "workload_boundary" {
  statement {
    sid    = "AllowWorkloadServices"
    effect = "Allow"
    actions = [
      "apigateway:*",
      "athena:*",
      "cloudwatch:*",
      "dynamodb:*",
      "ecr:*",
      "events:*",
      "glue:*",
      "kms:*",
      "lambda:*",
      "logs:*",
      "s3:*",
      "secretsmanager:*",
      "sns:*",
      "sqs:*",
      "xray:*",
    ]
    resources = ["*"]
  }

  statement {
    sid       = "DenyIdentityAndAccountChanges"
    effect    = "Deny"
    actions   = ["iam:*", "organizations:*", "account:*", "sts:AssumeRole"]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "workload_boundary" {
  name        = local.boundary_name
  description = "Permissions boundary required on every IAM role that CI creates."
  policy      = data.aws_iam_policy_document.workload_boundary.json
}

data "aws_iam_policy_document" "ci_apply_iam" {
  statement {
    sid       = "ReadIam"
    actions   = ["iam:Get*", "iam:List*"]
    resources = ["*"]
  }

  # Roles may be created, and get policies, only if they carry the boundary.
  statement {
    sid = "ManageBoundedWorkloadRoles"
    actions = [
      "iam:CreateRole",
      "iam:PutRolePermissionsBoundary",
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
      "iam:PutRolePolicy",
      "iam:DeleteRolePolicy",
    ]
    resources = ["arn:${local.partition}:iam::${local.account_id}:role/${var.workload_prefix}-*"]

    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = [aws_iam_policy.workload_boundary.arn]
    }
  }

  statement {
    sid = "MaintainWorkloadRoles"
    actions = [
      "iam:DeleteRole",
      "iam:UpdateRole",
      "iam:UpdateRoleDescription",
      "iam:UpdateAssumeRolePolicy",
      "iam:TagRole",
      "iam:UntagRole",
      "iam:PassRole",
    ]
    resources = ["arn:${local.partition}:iam::${local.account_id}:role/${var.workload_prefix}-*"]
  }

  statement {
    sid = "ManageWorkloadPolicies"
    actions = [
      "iam:CreatePolicy",
      "iam:DeletePolicy",
      "iam:CreatePolicyVersion",
      "iam:DeletePolicyVersion",
      "iam:SetDefaultPolicyVersion",
      "iam:TagPolicy",
      "iam:UntagPolicy",
    ]
    resources = ["arn:${local.partition}:iam::${local.account_id}:policy/${var.workload_prefix}-*"]
  }

  # The boundary's name matches the prefix above, so explicitly forbid CI
  # from editing or removing it. Explicit Deny always wins.
  statement {
    sid    = "ProtectBoundary"
    effect = "Deny"
    actions = [
      "iam:CreatePolicyVersion",
      "iam:DeletePolicy",
      "iam:DeletePolicyVersion",
      "iam:SetDefaultPolicyVersion",
    ]
    resources = [aws_iam_policy.workload_boundary.arn]
  }

  statement {
    sid       = "NoBoundaryRemoval"
    effect    = "Deny"
    actions   = ["iam:DeleteRolePermissionsBoundary"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "ci_apply_iam" {
  name   = "fenced-iam-for-workloads"
  role   = aws_iam_role.ci_apply.id
  policy = data.aws_iam_policy_document.ci_apply_iam.json
}
