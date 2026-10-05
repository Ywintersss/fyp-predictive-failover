# syntax=docker/dockerfile:1
#
# In-house Patroni image (D63, OQ31 Option 1).
# Base: official postgres:17 with its entrypoint replaced, so Patroni (not
# docker-entrypoint.sh) runs initdb and owns the cluster.
#
# Pin the base by digest. Get it with:
#   docker pull postgres:17-trixie
#   docker inspect --format '{{index .RepoDigests 0}}' postgres:17-trixie
ARG PG_BASE=postgres:17-trixie@sha256:d74eeac9a635390a49bc21bd49fccd973de707e2a53a76ac49b552b8712ec46f
FROM ${PG_BASE}

ARG PATRONI_VERSION=4.1.5
ARG PSYCOPG_VERSION=3.3.6

# Patroni's runtime. Debian blocks pip on system Python (PEP 668), so use a venv.
# curl is only for debugging the REST API from inside the pod.
RUN apt-get update \
 && apt-get install -y --no-install-recommends python3 python3-venv curl \
 && rm -rf /var/lib/apt/lists/*

RUN python3 -m venv /opt/patroni \
 && /opt/patroni/bin/pip install --no-cache-dir \
      "patroni[etcd3]==${PATRONI_VERSION}" \
      "psycopg[binary]==${PSYCOPG_VERSION}" \
 && /opt/patroni/bin/pip freeze > /opt/patroni/requirements.lock

# The official image already appends /usr/lib/postgresql/17/bin to PATH.
ENV PATH=/opt/patroni/bin:$PATH

# PGDATA is a SUBFOLDER of the volume mount (/home/postgres/pgdata).
# A fresh EBS ext4 volume contains lost+found and initdb refuses a non-empty
# directory. kind's local-path storage has no lost+found, so getting this
# wrong only fails on EKS.
ENV PGDATA=/home/postgres/pgdata/data \
    PATRONI_CONFIG=/etc/patroni/patroni.yml

RUN mkdir -p /home/postgres/pgdata /etc/patroni \
 && chown -R postgres:postgres /home/postgres \
 && chmod 700 /home/postgres/pgdata

COPY --chmod=0755 entrypoint.sh /usr/local/bin/patroni-entrypoint.sh

USER postgres
WORKDIR /home/postgres

# 5432 PostgreSQL, 8008 Patroni REST API
EXPOSE 5432 8008

ENTRYPOINT ["/usr/local/bin/patroni-entrypoint.sh"]