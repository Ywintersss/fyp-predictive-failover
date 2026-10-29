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

# Repository setup by its documented method: postgresql-common (from Debian's
# own signed archive, and a dependency of pgbouncer anyway) ships
# apt.postgresql.org.sh and the PGDG signing keyring, so no key is fetched over
# the network. The script reads the codename from /etc/os-release.
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates postgresql-common \
 && /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y \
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
