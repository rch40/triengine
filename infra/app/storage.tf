# ---------- S3: raw activity streams ----------

resource "aws_s3_bucket" "raw" {
  bucket        = "${local.name}-raw-${local.account_id}-${local.region}"
  force_destroy = true # Raw data can be re-fetched from Strava.
}

resource "aws_s3_bucket_public_access_block" "raw" {
  bucket                  = aws_s3_bucket.raw.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "raw" {
  bucket = aws_s3_bucket.raw.id
  rule {
    object_ownership = "BucketOwnerEnforced" # ACLs off; IAM policies only.
  }
}

# SSE-KMS with the AWS managed key (aws/s3): no monthly key fee, and every
# decrypt is a KMS call that lands in CloudTrail. The bucket key caches a
# data key per bucket so we don't pay for a KMS request per object.
resource "aws_s3_bucket_server_side_encryption_configuration" "raw" {
  bucket = aws_s3_bucket.raw.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "aws:kms"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "raw" {
  bucket = aws_s3_bucket.raw.id

  rule {
    id     = "raw-streams-to-ia"
    status = "Enabled"
    filter {
      prefix = "raw/"
    }
    # Old workouts are rarely read: Standard-IA is ~45% cheaper to store, but
    # charges per GB retrieved and bills objects under 128 KB as 128 KB.
    transition {
      days          = 90
      storage_class = "STANDARD_IA"
    }
  }

  rule {
    id     = "abort-incomplete-uploads"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

data "aws_iam_policy_document" "raw_bucket" {
  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.raw.arn,
      "${aws_s3_bucket.raw.arn}/*",
    ]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "raw" {
  bucket     = aws_s3_bucket.raw.id
  policy     = data.aws_iam_policy_document.raw_bucket.json
  depends_on = [aws_s3_bucket_public_access_block.raw]
}

# ---------- DynamoDB: activity summaries ----------

resource "aws_dynamodb_table" "activities" {
  name = "${local.name}-activities"

  # On-demand: pay per request, nothing when idle. Right for spiky,
  # low-volume traffic like webhooks.
  billing_mode = "PAY_PER_REQUEST"

  hash_key  = "athlete_id"
  range_key = "activity_id"

  attribute {
    name = "athlete_id"
    type = "N"
  }
  attribute {
    name = "activity_id"
    type = "N"
  }
  attribute {
    name = "start_date"
    type = "S"
  }

  # Local secondary index: same partition key, different sort key. Phase 2
  # queries "this athlete's activities in time order" to find a run that
  # starts right after a ride. LSIs can only be created with the table.
  local_secondary_index {
    name            = "by_start_date"
    range_key       = "start_date"
    projection_type = "ALL"
  }

  point_in_time_recovery {
    enabled = true
  }

  # Encryption at rest is always on. Default = AWS owned key (free).
}
