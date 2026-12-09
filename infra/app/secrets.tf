# Two secrets, so each function can read only what it needs:
#   webhook: verify_token, subscription_id, athlete_id   (ingestion reads)
#   oauth:   client_id, client_secret, access/refresh tokens (worker reads + writes)
#
# Terraform creates the empty containers only. You put the values in with
# scripts/strava_setup.py, so they never appear in Terraform state or the repo.
# Encrypted with the AWS managed key aws/secretsmanager (no key fee).
# Cost: $0.40 per secret per month.

resource "aws_secretsmanager_secret" "webhook" {
  name        = "${local.name}/strava-webhook"
  description = "Strava webhook verify token, subscription id and athlete id"
  # 0 = delete immediately on destroy, so you can re-create the same name.
  # Fine for a learning project; production would keep the 7-30 day window.
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret" "oauth" {
  name                    = "${local.name}/strava-oauth"
  description             = "Strava OAuth client and tokens (worker refreshes them)"
  recovery_window_in_days = 0
}
