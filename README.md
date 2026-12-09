# TriEngine

Event-driven Strava webhook pipeline on AWS that detects bike-to-run brick
workouts and calculates aerobic decoupling.

## Layout

- `infra/bootstrap/`: one-time foundation, applied locally: Terraform state
  bucket (S3, versioned, encrypted, TLS-only, S3-native locking) and a monthly
  AWS Budget.
- `app/`: Python 3.13 code for both Lambda functions (FastAPI ingestion
  behind Mangum, SQS worker), tests and the Dockerfile.
- `infra/app/`: the application stack: API Gateway, Lambda, SQS + DLQ, S3,
  DynamoDB, Secrets Manager, ECR, CloudWatch alarms.
- `scripts/`: build/push the image, Strava OAuth and webhook setup.
- `docs/phase1-deploy.md`: how to deploy Phase 1, and why it's built this way.
- `infra/ci-access/`: GitHub OIDC provider, plan/apply roles and a permissions
  boundary. Not applied yet: the AWS account type in use blocks OIDC providers
  until advanced features are activated.
- `.github/workflows/app.yml`: ruff, pytest, image build and Trivy scan.
- `.github/workflows/terraform.yml`: fmt/validate on every push and PR. Plan
  and apply jobs switch on once `AWS_PLAN_ROLE_ARN` is set.

## Bootstrap (from a laptop)

```bash
aws login --profile triengine
export AWS_PROFILE=triengine-tf          # credential_process bridge profile
cd infra/bootstrap
cp terraform.tfvars.example terraform.tfvars
terraform init && terraform apply
cp backend.tf.example backend.tf   # set bucket name from `terraform output state_bucket`
terraform init -migrate-state
```
