# syntax=docker/dockerfile:1
#
# In-house PgBouncer image (D122). PgBouncer publishes no official image, so
# this installs the PostgreSQL project's own Debian package from
# apt.postgresql.org on the same Debian release as the Patroni image
# (postgres:17-trixie).
#
# Pin the base by index digest. ECR Public's Docker Official Images mirror is
# used instead of Docker Hub to avoid the anonymous pull limit (D71); it
# serves the same index digest. Get it with:
#   docker buildx imagetools inspect public.ecr.aws/docker/library/debian:trixie-slim
ARG DEBIAN_BASE=public.ecr.aws/docker/library/debian:trixie-slim@sha256:f6b08b09a05725f9431502d3b5714f5c4576e82c1a84fa1debe0c24a7e0c3ec4

# ---------------------------------------------------------------- key stage
# Fetches the apt.postgresql.org signing key and refuses it unless its
# fingerprint is the one published on https://www.postgresql.org/download/linux/debian/.
# curl and gnupg stay in this stage and never reach the final image.
FROM ${DEBIAN_BASE} AS pgdg-key
ARG PGDG_FINGERPRINT=B97B0AFCAA1A47F044F244A07FCC7D46ACCC4CF8
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl gnupg \
 && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL -o /pgdg.asc https://www.postgresql.org/media/keys/ACCC4CF8.asc \
 && fpr=$(gpg --show-keys --with-colons /pgdg.asc | awk -F: '$1 == "fpr" {print $10; exit}') \
 && if [ "$fpr" != "$PGDG_FINGERPRINT" ]; then \
      echo "PGDG key fingerprint is $fpr, expected $PGDG_FINGERPRINT" >&2; exit 1; \
    fi

# ---------------------------------------------------------------- final image
FROM ${DEBIAN_BASE}

# The build fails unless `pgbouncer --version` reports exactly this version.
# apt.postgresql.org drops old versions, so an exact apt pin would not
# survive; this check makes a silent version change impossible instead.
ARG PGBOUNCER_VERSION=1.26.1

# The Debian package (through postgresql-common) creates the system user
# postgres with the next free system ids, not fixed ones. The chart sets the
# uid and gid explicitly, so the build fails if the package ever picks others.
ARG PGBOUNCER_UID=100
ARG PGBOUNCER_GID=102

COPY --from=pgdg-key /pgdg.asc /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc

# The repository line is the one documented for apt.postgresql.org (manual
# setup), on this image's own codename. ca-certificates is needed for HTTPS.
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates \
 && . /etc/os-release \
 && echo "deb [signed-by=/usr/share/postgresql-common/pgdg/apt.postgresql.org.asc] https://apt.postgresql.org/pub/repos/apt ${VERSION_CODENAME}-pgdg main" \
      > /etc/apt/sources.list.d/pgdg.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends pgbouncer \
 && rm -rf /var/lib/apt/lists/*

# Version and uid gates, then record the exact package version for the CI summary.
# The package's sample config is removed so a pod without the mounted
# ConfigMap fails at start instead of running with Debian's defaults.
RUN got=$(pgbouncer --version | head -n 1) \
 && if [ "$got" != "PgBouncer ${PGBOUNCER_VERSION}" ]; then \
      echo "Expected 'PgBouncer ${PGBOUNCER_VERSION}', got '$got'" >&2; exit 1; \
    fi \
 && if [ "$(id -u postgres):$(id -g postgres)" != "${PGBOUNCER_UID}:${PGBOUNCER_GID}" ]; then \
      echo "postgres is $(id -u postgres):$(id -g postgres), expected ${PGBOUNCER_UID}:${PGBOUNCER_GID}" >&2; exit 1; \
    fi \
 && mkdir -p /opt/pgbouncer \
 && dpkg-query -W -f='${Version}\n' pgbouncer > /opt/pgbouncer/VERSION \
 && rm -f /etc/pgbouncer/pgbouncer.ini /etc/pgbouncer/userlist.txt

COPY --chmod=0755 entrypoint.sh /usr/local/bin/pgbouncer-entrypoint.sh

ENV PGBOUNCER_CONFIG=/etc/pgbouncer/pgbouncer.ini

USER postgres

EXPOSE 6432

ENTRYPOINT ["/usr/local/bin/pgbouncer-entrypoint.sh"]
