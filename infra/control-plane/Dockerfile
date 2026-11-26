# syntax=docker/dockerfile:1
# fyp/control-plane (D266): the predictive control plane for linux/amd64 and
# linux/arm64. Built by .github/workflows/control-plane-image.yml with this
# folder as the context.
#
# Unlike fyp/loadgen it has no private dependency, so there is no SSH mount,
# no git, no openssh-client and no known_hosts (brief P6 4.5 item 1).
#
# Local build:
#   docker buildx build -t control-plane:local infra/control-plane

# Same base and uv as fyp/loadgen (D184, P1), pinned by index digest.
# Python 3.13 on Debian trixie (lists linux/amd64 and linux/arm64). The base
# keeps sh, gzip, tail, head, wc and sha256sum, which the chunked copy-out
# runs inside the pod (D247; lib/copy_out.py).
ARG PYTHON_IMAGE=public.ecr.aws/docker/library/python:3.13-slim-trixie@sha256:ae14d4ce8771606477a81446e7ef429edd6762305fc50c84507c1041fa8285d1

# uv 0.12.19, pinned by index digest; only its binary is copied into the builder.
FROM ghcr.io/astral-sh/uv:0.12.19@sha256:04d046b13e60d6bcec73cbc5e1cad25d680dea90c8573340950a0ac2d1aef424 AS uv

FROM ${PYTHON_IMAGE} AS builder
COPY --from=uv /uv /usr/local/bin/uv
# Use the base image's Python, never a downloaded one; write bytecode now so the
# final image never has to; copy files rather than hard-link out of the cache.
ENV UV_PYTHON_DOWNLOADS=never \
    UV_PYTHON=/usr/local/bin/python3.13 \
    UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PROJECT_ENVIRONMENT=/opt/venv
WORKDIR /src
COPY pyproject.toml uv.lock .python-version ./
COPY fyp_control_plane/ fyp_control_plane/
# Non-editable, with the server extra: the venv holds real copies of the
# package and its pinned server dependencies, so it works without /src.
RUN uv sync --frozen --no-dev --no-editable --extra server

FROM ${PYTHON_IMAGE}
RUN groupadd --system --gid 10001 cp \
 && useradd --system --uid 10001 --gid 10001 --no-create-home --shell /usr/sbin/nologin cp
# Same absolute path as in the builder: the venv's scripts carry absolute shebangs.
COPY --from=builder /opt/venv /opt/venv
# The commit this image was built from. Last, so a new commit rebuilds only this layer.
ARG CP_REVISION=unknown
ENV PATH=/opt/venv/bin:$PATH \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    CP_REVISION=${CP_REVISION}
USER 10001:10001
EXPOSE 8080
# Exec form: Python is PID 1 and receives SIGTERM.
ENTRYPOINT ["fyp-cp"]
CMD ["serve"]
