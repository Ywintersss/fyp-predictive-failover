# syntax=docker/dockerfile:1
# fyp/demo-control (plan 9.1, D365): the Experiment Control API and the scripts
# it runs, for linux/amd64 and linux/arm64. Built by
# .github/workflows/demo-control-image.yml.
#
# The build context is the REPOSITORY ROOT (the image holds files from
# infra/scripts/, infra/charts/control-plane/ and infra/demo/):
#   docker buildx build --ssh default -f infra/demo/Dockerfile -t demo-control:local .
# infra/demo/Dockerfile.dockerignore is an allow-list: only the files copied
# below enter the context.
#
# The contract (wallet-contract, a private git dependency) is fetched over SSH
# through a BuildKit SSH mount (D124), as fyp/loadgen: the key stays in the
# ssh-agent and never enters a layer. GitHub's host key is pinned in
# infra/demo/github_known_hosts (a copy of infra/loadgen's).

# The Load Generator's base, pinned by index digest: Python 3.13.18 on Debian
# trixie (linux/amd64 and linux/arm64). Debian slim brings bash, GNU coreutils
# (date with %N, timeout, mktemp), sed, grep and mawk.
ARG PYTHON_IMAGE=public.ecr.aws/docker/library/python:3.13-slim-trixie@sha256:ae14d4ce8771606477a81446e7ef429edd6762305fc50c84507c1041fa8285d1
# Set by BuildKit per platform; declared here so a FROM line can use it.
ARG TARGETARCH

# uv 0.12.19, pinned by index digest; only its binary is copied into the builder.
FROM ghcr.io/astral-sh/uv:0.12.19@sha256:04d046b13e60d6bcec73cbc5e1cad25d680dea90c8573340950a0ac2d1aef424 AS uv

# kubectl v1.36.4: the minor of both clusters (EKS kubernetes_version 1.36 in
# infra/terraform/env/lab.tfvars.json; kind node v1.36.4 in
# infra/local/kind-fyp.yaml). BuildKit checks each download against the
# sha256 published at dl.k8s.io/release/v1.36.4/bin/linux/<arch>/kubectl.sha256.
FROM scratch AS kubectl-amd64
ADD --checksum=sha256:8b8f088da2dab964f853b38464033b1be15ede2839eca751482357c45abdd05a --chmod=0755 \
    https://dl.k8s.io/release/v1.36.4/bin/linux/amd64/kubectl /kubectl
FROM scratch AS kubectl-arm64
ADD --checksum=sha256:0ecf44450ee6063bf19dd166a103ee6df4a9034455c2abce626e6eea657d73fb --chmod=0755 \
    https://dl.k8s.io/release/v1.36.4/bin/linux/arm64/kubectl /kubectl
FROM kubectl-${TARGETARCH} AS kubectl

FROM ${PYTHON_IMAGE} AS builder
# git and ssh for uv's git dependency. Builder stage only.
RUN apt-get update \
 && apt-get install -y --no-install-recommends git openssh-client \
 && rm -rf /var/lib/apt/lists/*
COPY --from=uv /uv /usr/local/bin/uv
COPY --chmod=0644 infra/demo/github_known_hosts /root/.ssh/known_hosts
ENV UV_PYTHON_DOWNLOADS=never \
    UV_PYTHON=/usr/local/bin/python3.13 \
    UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PROJECT_ENVIRONMENT=/opt/venv \
    GIT_SSH_COMMAND="ssh -o StrictHostKeyChecking=yes -o BatchMode=yes"
WORKDIR /src
COPY infra/demo/pyproject.toml infra/demo/uv.lock infra/demo/.python-version ./
COPY infra/demo/demo_control/ demo_control/
# Non-editable: the venv holds real copies of the package and the contract.
RUN --mount=type=ssh uv sync --frozen --no-dev --no-editable

FROM ${PYTHON_IMAGE}
# jq for the scripts (Debian trixie's package; apt packages are not pinned in
# this repository's images).
RUN apt-get update \
 && apt-get install -y --no-install-recommends jq \
 && rm -rf /var/lib/apt/lists/*
# Non-root, with a home for kubectl's discovery cache (~/.kube/cache). The pod
# mounts emptyDirs on /home/demo and /tmp; the image has no ~/.kube/config and
# no KUBECONFIG (lib/target.sh refuses both).
RUN groupadd --system --gid 10001 demo \
 && useradd --system --uid 10001 --gid 10001 --home-dir /home/demo --create-home --shell /usr/sbin/nologin demo
COPY --from=kubectl /kubectl /usr/local/bin/kubectl
COPY --from=builder /opt/venv /opt/venv

# The repository subset, in the repository's layout under /opt/fyp. The list
# is demo_control/selfcheck.py's REQUIRED_FILES; tests/test_image_files.py
# checks this file, the dockerignore and the workflow against it.
# A3 (demo-a3.md 4.1):
COPY infra/scripts/cp-ctl.sh infra/scripts/netchaos.sh infra/scripts/freeze-kill.sh \
     infra/scripts/switchover.sh infra/scripts/pre-run-gate.sh infra/scripts/db-reset.sh \
     /opt/fyp/infra/scripts/
COPY infra/scripts/lib/target.sh infra/scripts/lib/copy_out.py /opt/fyp/infra/scripts/lib/
# A4 (demo-a4.md Section 5):
COPY infra/scripts/experiment/demo-run.sh /opt/fyp/infra/scripts/experiment/
COPY infra/scripts/experiment/lib/scenario.py /opt/fyp/infra/scripts/experiment/lib/
COPY infra/scripts/experiment/scenarios/slow-then-crash.yaml infra/scripts/experiment/scenarios/slow-recovers.yaml \
     /opt/fyp/infra/scripts/experiment/scenarios/
COPY infra/charts/control-plane/values-eks.yaml infra/charts/control-plane/values-local.yaml \
     /opt/fyp/infra/charts/control-plane/
# The API's own source (plan 9.1); the installed copy is the one in /opt/venv.
COPY infra/demo/pyproject.toml infra/demo/uv.lock /opt/fyp/infra/demo/
COPY infra/demo/demo_control/ /opt/fyp/infra/demo/demo_control/
# The run folders' parent; the pod mounts an emptyDir on .../demo.
RUN mkdir -p /opt/fyp/docs/evidence/demo \
 && chown 10001:10001 /opt/fyp/docs/evidence /opt/fyp/docs/evidence/demo

# The commit this image was built from. Last, so a new commit rebuilds only this layer.
ARG FYP_IMAGE_REV=unknown
ENV PATH=/opt/venv/bin:$PATH \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    HOME=/home/demo \
    TMPDIR=/tmp \
    FYP_REPO_ROOT=/opt/fyp \
    FYP_TARGET=incluster \
    DEMO_TARGET=incluster \
    FYP_IMAGE_REV=${FYP_IMAGE_REV}
USER 10001:10001
WORKDIR /opt/fyp
EXPOSE 8080
# Exec form: Python is PID 1 and receives SIGTERM, so a run in progress gets
# its own SIGTERM and up to 210 s (plan 5.3 item 3; ruling P6).
ENTRYPOINT ["demo-control"]
