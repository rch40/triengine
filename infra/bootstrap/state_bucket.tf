# Remote state bucket for every TriEngine stack.
#
# Chicken-and-egg: this stack creates the bucket that will hold its own state,
# so the first apply uses local state. Afterwards, copy backend.tf.example to
# backend.tf and run `terraform init -migrate-state` (see the setup guide).

locals {
  # Bucket names are global across all AWS accounts, so include the account ID
  # and region to make the name unique and self-describing.
  state_bucket_name = "triengine-tfstate-${data.aws_caller_identity.current.account_id}-${var.region}"
}

resource "aws_s3_bucket" "tfstate" {
  bucket = local.state_bucket_name

  # Losing state means Terraform forgets what it manages. Refuse to destroy.
  lifecycle {
    prevent_destroy = true
  }
}

# Versioning lets you roll back a corrupted or wrongly-written state file.
resource "aws_s3_bucket_versioning" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  versioning_configuration {
    status = "Enabled"
  }
}

# SSE-S3 (AES256) costs nothing. SSE-KMS with a customer managed key adds
# key-level access control and CloudTrail auditing of every decrypt, but a
# customer managed key costs about $1 a month. A good SAA comparison to know.
resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# State can contain secrets. Block every form of public access.
resource "aws_s3_bucket_public_access_block" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Disable ACLs entirely; access is decided only by IAM and bucket policies.
resource "aws_s3_bucket_ownership_controls" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# Keep old state versions for 90 days, then expire them, so versioning
# doesn't grow storage forever. Also clean up failed multipart uploads.
resource "aws_s3_bucket_lifecycle_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  rule {
    id     = "expire-old-state-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days           = 90
      newer_noncurrent_versions = 10
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  depends_on = [aws_s3_bucket_versioning.tfstate]
}

# Deny any request not made over TLS. An explicit Deny in a resource policy
# beats any Allow anywhere: a core IAM policy-evaluation rule on both exams.
data "aws_iam_policy_document" "tfstate_bucket" {
  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]

    resources = [
      aws_s3_bucket.tfstate.arn,
      "${aws_s3_bucket.tfstate.arn}/*",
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

resource "aws_s3_bucket_policy" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  policy = data.aws_iam_policy_document.tfstate_bucket.json

  depends_on = [aws_s3_bucket_public_access_block.tfstate]
}
