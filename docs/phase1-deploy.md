# Phase 1: deploy the pipeline core

```
Strava ──POST──▶ API Gateway (HTTP API) ──▶ ingestion λ ──▶ SQS ──▶ worker λ ──▶ Strava API
                                                │            │           ├──▶ S3 (raw streams)
                                     Secrets Manager        DLQ          └──▶ DynamoDB (summaries)
```

Everything runs from your laptop for now (Git Bash on Windows works). CI
lints, tests, builds and scans the image, and runs `terraform validate`, but
can't reach AWS until GitHub OIDC is possible on this account.

## Before you start

- Docker Desktop running, Python 3.13, Terraform 1.17, AWS CLI.
- `aws login --profile triengine`, then `export AWS_PROFILE=triengine-tf`
  (the credential_process bridge from Phase 0; Terraform, boto3 and the
  scripts all use it).
- A Strava API application at <https://www.strava.com/settings/api>. Set
  **Authorization Callback Domain** to `localhost`. Note the Client ID and
  Client Secret.

## 1. Initialise the app stack

```bash
cd infra/app
cp backend.hcl.example backend.hcl        # set bucket = triengine-tfstate-<account-id>-us-east-2
terraform init -backend-config=backend.hcl
```

State goes to `app/terraform.tfstate` in the Phase 0 bucket, next to
`bootstrap/terraform.tfstate`.

## 2. Create the ECR repository first

Lambda can't be created from an image that doesn't exist yet, so the very
first apply creates only the registry:

```bash
terraform apply -target=aws_ecr_repository.app -target=aws_ecr_lifecycle_policy.app
```

`-target` is for exactly this kind of bootstrap. Don't make it a habit: it
skips the rest of the graph.

## 3. Build and push the image

```bash
cd ../..
./scripts/build_and_push.sh
```

It prints a tag such as `a1b2c3d`. Tags are immutable in ECR, so a dirty
working tree gets a timestamp suffix.

## 4. Apply everything

```bash
cp infra/app/terraform.tfvars.example infra/app/terraform.tfvars
# set image_tag (and alarm_email if you want alarm emails)
terraform -chdir=infra/app apply
```

Check it's alive:

```bash
curl "$(terraform -chdir=infra/app output -raw webhook_url | sed 's/webhook$/health/')"
# {"status":"ok"}
```

If you set `alarm_email`, click the SNS confirmation email.

## 5. Connect Strava

```bash
python -m venv .venv && source .venv/Scripts/activate   # macOS/Linux: .venv/bin/activate
pip install -r app/requirements-dev.txt

python scripts/strava_setup.py auth        # stores tokens + a random verify token
python scripts/strava_setup.py subscribe   # Strava calls GET /webhook to verify
python scripts/strava_setup.py status
```

`auth` opens the Strava consent screen; after you click Authorize the browser
lands on a `localhost` page that doesn't load. Paste that URL back into the
script. Tokens go straight into Secrets Manager.

## 6. Try it

Edit the title of one of your activities on Strava (that sends an `update`
event), or upload a new one. Then:

```bash
aws logs tail /aws/lambda/triengine-ingestion --since 10m
aws logs tail /aws/lambda/triengine-worker --since 10m
aws dynamodb scan --table-name triengine-activities --max-items 5
aws s3 ls "s3://$(terraform -chdir=infra/app output -raw raw_bucket)/raw/streams/" --recursive
```

X-Ray: CloudWatch console > Traces shows each invocation with its cold
start (Init) and run time. Seeing the calls *inside* the function (Strava,
S3, DynamoDB) needs SDK instrumentation; AWS now steers new code to
OpenTelemetry (ADOT) for that, a good Phase 2 add-on.

Only new events come through the webhook. Backfilling your history is a
Phase 2 job.

## Deploying a code change

```bash
./scripts/build_and_push.sh                     # new tag
terraform -chdir=infra/app apply -var image_tag=<new tag>
```

## When something lands in the DLQ

The `triengine-dlq-not-empty` alarm fires. Read the message, fix the cause,
then move it back to the main queue:

```bash
aws sqs receive-message --queue-url "$(terraform -chdir=infra/app output -raw events_dlq_url)"
aws sqs start-message-move-task --source-arn <DLQ ARN>   # redrive to the source queue
```

## Cost

Roughly $1 a month at one athlete's volume, taken from your credits:

| Item | Cost |
| --- | --- |
| Secrets Manager, 2 secrets | $0.80/month |
| CloudWatch alarms, 4 | $0.40/month (free under the 10-alarm free tier) |
| ECR storage, ~10 images | a few cents |
| Lambda, API Gateway, SQS, DynamoDB on-demand, S3, X-Ray | ~$0 at a few events a day |

No NAT gateway, no always-on database, nothing billed per hour.

## Tear down

```bash
python scripts/strava_setup.py unsubscribe
terraform -chdir=infra/app destroy -var image_tag=<any tag>
```

## Why it's built this way (exam notes)

- **Webhook → queue → worker (decoupling).** Strava wants a 200 within 2
  seconds and retries up to three times. The ingestion function only
  validates and enqueues, so Strava's speed never depends on Strava's own
  API. Classic SAA "decouple with SQS" answer.
- **HTTP API vs REST API.** HTTP APIs are cheaper and lower latency. REST
  APIs add usage plans, API keys, request validation, WAF and X-Ray. A
  webhook needs none of them. (DVA loves this comparison.)
- **Lambda permission vs IAM role.** API Gateway invokes the function through
  a *resource-based policy* on the function (`aws_lambda_permission`). The
  function's *execution role* is what the code itself can do. Two different
  directions of trust.
- **SQS visibility timeout = 6× function timeout.** AWS's guidance for SQS
  event sources, so a slow batch isn't delivered twice while still running.
- **Partial batch responses.** `ReportBatchItemFailures` returns only the
  failed message IDs. Without it, one bad message retries the whole batch.
- **DLQ + maxReceiveCount 5.** Poison messages stop retrying and wait for a
  human. Redrive sends them back once fixed.
- **Event source mapping `maximum_concurrency`.** Caps parallel workers
  (Strava allows 100 requests per 15 minutes) without reserved concurrency,
  which new accounts often can't set because their concurrency quota is low.
- **Idempotent writes.** SQS standard queues are at-least-once. The worker
  overwrites by primary key, so a duplicate does no harm.
- **DynamoDB on-demand + LSI.** On-demand bills per request (nothing when
  idle). The `by_start_date` local secondary index orders an athlete's
  activities by time for Phase 2's brick detection. LSIs must be created
  with the table; GSIs can be added later.
- **Secrets Manager vs Parameter Store.** Secrets Manager costs $0.40 per
  secret but supports rotation and is what the worker writes refreshed
  tokens to. Parameter Store SecureString is free (standard tier) and fine
  for static config. Splitting the secrets lets the ingestion role read the
  verify token without ever seeing your OAuth tokens.
- **Encryption.** S3 uses SSE-KMS with the AWS managed key and an S3 Bucket
  Key (fewer KMS calls). Secrets Manager uses `aws/secretsmanager`. SQS uses
  SSE-SQS. DynamoDB is always encrypted (AWS owned key). A customer managed
  key ($1/month each) would add key-policy control and cross-account use.
- **S3 lifecycle.** Raw streams move to Standard-IA after 90 days. IA bills a
  128 KB minimum per object and a retrieval fee, so it pays off only for
  data you rarely read.
- **Container image Lambda.** Up to 10 GB, same image locally and in Lambda,
  and ECR scans it on push. Zip packages cold-start a little faster; images
  are easier to reproduce. One image serves both functions;
  `image_config.command` picks the handler.
- **Privacy.** GPS streams (`latlng`) are never requested, and map
  polylines and start/end coordinates are dropped before storage.
