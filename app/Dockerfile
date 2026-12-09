# One image, two Lambda functions. Terraform picks the handler per function
# with image_config.command, so ingestion and worker always ship the same code.

# ---- build stage: install dependencies into a clean folder ----
FROM public.ecr.aws/lambda/python:3.13 AS build
COPY requirements.txt /tmp/requirements.txt
RUN pip install --no-cache-dir --target /asset -r /tmp/requirements.txt

# ---- runtime stage: base image + dependencies + our code, nothing else ----
FROM public.ecr.aws/lambda/python:3.13
COPY --from=build /asset ${LAMBDA_TASK_ROOT}
COPY src/triengine ${LAMBDA_TASK_ROOT}/triengine

# Lambda always runs functions as an unprivileged sandbox user, but declaring a
# non-root user keeps local `docker run` and image scanners honest too.
USER 1000:1000

# Default handler; the worker function overrides it in Terraform.
CMD ["triengine.ingestion.handler"]
