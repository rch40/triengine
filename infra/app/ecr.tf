# One private repository holds the app image used by both Lambda functions.
resource "aws_ecr_repository" "app" {
  name = local.name

  # IMMUTABLE: a tag can never be pushed twice, so "abc123" always means the
  # same bytes. Lambda pins the image digest at deploy time anyway.
  image_tag_mutability = "IMMUTABLE"

  # Basic scanning: free CVE scan of OS packages on every push.
  image_scanning_configuration {
    scan_on_push = true
  }

  # Lets `terraform destroy` remove the repo even when it still has images.
  force_delete = true
}

# Storage costs $0.10/GB-month: keep the 10 newest images, expire the rest.
resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the 10 newest images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 10
      }
      action = { type = "expire" }
    }]
  })
}
