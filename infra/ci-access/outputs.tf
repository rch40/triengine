output "ci_plan_role_arn" {
  description = "GitHub repository variable AWS_PLAN_ROLE_ARN."
  value       = aws_iam_role.ci_plan.arn
}

output "ci_apply_role_arn" {
  description = "GitHub environment variable AWS_APPLY_ROLE_ARN (production)."
  value       = aws_iam_role.ci_apply.arn
}

output "workload_boundary_arn" {
  description = "Set permissions_boundary to this on every aws_iam_role that CI manages."
  value       = aws_iam_policy.workload_boundary.arn
}

output "oidc_provider_arn" {
  value = aws_iam_openid_connect_provider.github.arn
}
