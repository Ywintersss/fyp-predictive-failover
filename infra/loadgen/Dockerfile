# syntax=docker/dockerfile:1
# fyp/loadgen (D122, D181): the Load Generator for linux/amd64 and linux/arm64.
# Built by .github/workflows/loadgen-image.yml with this folder as the context.
#
# The contract (wallet-contract, a private git dependency) is fetched over SSH
# through a BuildKit SSH mount (D124): the deploy key stays in the runner's
# ssh-agent and never enters a layer, a build argument or a file. GitHub's
# host key is committed in github_known_hosts and checked, never fetched.
#
# Local build (needs an ssh-agent holding a key that can read the wallet app):
#   docker buildx build --ssh default -t loadgen:local infra/loadgen

# Same base and uv as fyp/wallet-services (D169, D184), pinned by index digest.
# Python 3.13.18 on Debian trixie (lists linux/amd64 and linux/arm64).
ARG PYTHON_IMAGE=public.ecr.aws/docker/library/python:3.13-slim-trixie@sha256:ae14d4ce8771606477a81446e7ef429edd6762305fc50c84507c1041fa8285d1

# uv 0.12.19, pinned by index digest; only its binary is copied into the builder.
FROM ghcr.io/astral-sh/uv:0.12.19@sha256:04d046b13e60d6bcec73cbc5e1cad25d680dea90c8573340950a0ac2d1aef424 AS uv

FROM ${PYTHON_IMAGE} AS builder
# git and ssh for uv's git dependency. Builder stage only: neither reaches the final image.
RUN apt-get update \
 && apt-get install -y --no-install-recommends git openssh-client \
 && rm -rf /var/lib/apt/lists/*
COPY --from=uv /uv /usr/local/bin/uv
# The builder runs as root, so root's known_hosts is the one ssh reads.
COPY --chmod=0644 github_known_hosts /root/.ssh/known_hosts
# Use the base image's Python, never a downloaded one; write bytecode now so the
# final image never has to; copy files rather than hard-link out of the cache.
ENV UV_PYTHON_DOWNLOADS=never \
    UV_PYTHON=/usr/local/bin/python3.13 \
    UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PROJECT_ENVIRONMENT=/opt/venv \
    GIT_SSH_COMMAND="ssh -o StrictHostKeyChecking=yes -o BatchMode=yes"
WORKDIR /src
COPY pyproject.toml uv.lock .python-version ./
COPY loadgen/ loadgen/
# Non-editable: the venv holds real copies of the package and the contract,
# so it works without /src.
RUN --mount=type=ssh uv sync --frozen --no-dev --no-editable

FROM ${PYTHON_IMAGE}
RUN groupadd --system --gid 10001 loadgen \
 && useradd --system --uid 10001 --gid 10001 --no-create-home --shell /usr/sbin/nologin loadgen
# Same absolute path as in the builder: the venv's scripts carry absolute shebangs.
COPY --from=builder /opt/venv /opt/venv
# The commit this image was built from, recorded in every run manifest.
# Last, so a new commit rebuilds only this layer.
ARG LOADGEN_REVISION=unknown
ENV PATH=/opt/venv/bin:$PATH \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    LOADGEN_REVISION=${LOADGEN_REVISION}
USER 10001:10001
EXPOSE 8080
# Exec form: Python is PID 1 and receives SIGTERM, so a run in progress can
# end with end_reason "stopped".
ENTRYPOINT ["loadgen"]
CMD ["serve"]
