#!/usr/bin/env bash
# Build the app image and push it to ECR. Prints the tag for `terraform apply`.
#
#   AWS_PROFILE=triengine-tf ./scripts/build_and_push.sh
#
# Works in Git Bash on Windows, macOS and Linux. Needs Docker running.
set -euo pipefail

: "${AWS_PROFILE:=triengine-tf}"
export AWS_PROFILE
REGION="${AWS_REGION:-us-east-2}"
REPO_NAME="${REPO_NAME:-triengine}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
REGISTRY="${ACCOUNT_ID}.dkr.ecr.${REGION}.amazonaws.com"

# ECR tags are immutable, so every build needs a new tag: commit SHA, plus a
# timestamp when the working tree has uncommitted changes.
TAG="$(git -C "$ROOT" rev-parse --short HEAD)"
if [ -n "$(git -C "$ROOT" status --porcelain -- app)" ]; then
  TAG="${TAG}-dirty-$(date +%Y%m%d%H%M%S)"
fi
IMAGE="${REGISTRY}/${REPO_NAME}:${TAG}"

echo "Logging in to ${REGISTRY}"
aws ecr get-login-password --region "$REGION" |
  docker login --username AWS --password-stdin "$REGISTRY"

# --platform: Lambda runs these functions on x86_64.
# --provenance=false: Lambda rejects the multi-manifest "image index" that
# BuildKit creates by default when it adds provenance attestations.
docker build \
  --platform linux/amd64 \
  --provenance=false \
  -t "$IMAGE" \
  "$ROOT/app"

docker push "$IMAGE"

echo
echo "Pushed ${IMAGE}"
echo "Deploy with:"
echo "  terraform -chdir=infra/app apply -var image_tag=${TAG}"
