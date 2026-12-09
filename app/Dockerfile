# One image, two Lambda functions. Terraform picks the handler per function
# with image_config.command, so ingestion and worker always ship the same code.

# ---- build stage: install dependencies into a clean folder ----
FROM public.ecr.aws/lambda/python:3.13 AS build
COPY requirements.txt /tmp/requirements.txt
RUN pip install --no-cache-dir --target /asset -r /tmp/requirements.txt

# ---- runtime stage: base image + dependencies + our code, nothing else ----
FROM public.ecr.aws/lambda/python:3.13

# Security patches. Amazon Linux 2023 locks dnf to the release the image was
# built from ("deterministic upgrades"), so a plain `dnf upgrade` finds
# nothing. --releasever=latest pulls fixes published since then.
# skip_if_unavailable=0 makes the build fail if the repo can't be reached,
# instead of silently shipping unpatched packages.
# pip isn't needed at runtime, and its vendored libraries (msgpack, urllib3,
# setuptools) show up in scanners, so remove it from the final image.
RUN dnf -y upgrade --refresh --releasever=latest --setopt=amazonlinux.skip_if_unavailable=0 \
    && dnf clean all \
    && rm -rf /var/cache/dnf \
    && python3 -m pip uninstall -y pip \
    && rm -rf /var/lang/lib/python3.13/ensurepip

COPY --from=build /asset ${LAMBDA_TASK_ROOT}
COPY src/triengine ${LAMBDA_TASK_ROOT}/triengine

# Lambda always runs functions as an unprivileged sandbox user, but declaring a
# non-root user keeps local `docker run` and image scanners honest too.
USER 1000:1000

# Default handler; the worker function overrides it in Terraform.
CMD ["triengine.ingestion.handler"]
