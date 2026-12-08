#!/usr/bin/env bash
# Pins an image tag's index digest into a chart's values-local.yaml (D131).
# This script is the only thing that writes image digests into values files.
#
#   1. Resolves the tag's index digest with `docker buildx imagetools inspect`.
#   2. Refuses unless the index lists both linux/amd64 and linux/arm64 (D75).
#   3. Rewrites that image's `digest:` line and the two comment lines directly
#      above it (inserting them if missing), in the observability chart's style:
#          # <repository>:<tag>, index lists linux/amd64 + linux/arm64.
#          # Checked with `docker buildx imagetools inspect` on <date>.
#          digest: sha256:<64 hex>
#      Every other line is kept byte for byte.
#   4. Prints a diff. It never commits.
#
# Only repositories in the table below can be pinned. fyp/patroni is left out
# on purpose: the data-layer values must never change as a side effect, because
# any data-layer upgrade rolls the Patroni pods (D83).
#
# Usage (from anywhere inside the repo):
#   infra/scripts/pin-image.sh [--dry-run] <repository> <tag>
#   infra/scripts/pin-image.sh fyp/pgbouncer 1.26.1-abc1234
#   infra/scripts/pin-image.sh --dry-run haproxy 3.4.7
set -euo pipefail

# alias | full repository | chart | top-level key whose image.digest is pinned
TABLE="haproxy|public.ecr.aws/docker/library/haproxy|db-routing|haproxy
fyp/pgbouncer|public.ecr.aws/i6w7o2q3/fyp/pgbouncer|db-routing|pgbouncer
fyp/wallet-services|public.ecr.aws/i6w7o2q3/fyp/wallet-services|wallet|services
fyp/loadgen|public.ecr.aws/i6w7o2q3/fyp/loadgen|loadgen|loadgen
fyp/control-plane|public.ecr.aws/i6w7o2q3/fyp/control-plane|control-plane|controlPlane
fyp/demo-control|public.ecr.aws/i6w7o2q3/fyp/demo-control|demo-control|demoControl"

usage() {
  echo "usage: $0 [--dry-run] <repository> <tag>" >&2
  echo "known repositories (alias or full name):" >&2
  while IFS='|' read -r alias repo chart key; do
    echo "  ${alias}  ${repo}  -> infra/charts/${chart}/values-local.yaml ${key}.image.digest" >&2
  done <<< "${TABLE}"
  exit 2
}

dry_run=0
if [ "${1:-}" = "--dry-run" ]; then dry_run=1; shift; fi
[ "$#" -eq 2 ] || usage
want_repo="$1" tag="$2"

[[ "${tag}" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$ ]] || { echo "Not a valid tag: ${tag}" >&2; exit 2; }

command -v docker >/dev/null || { echo "docker not found" >&2; exit 1; }
docker buildx version >/dev/null 2>&1 || { echo "docker buildx not found" >&2; exit 1; }
command -v jq >/dev/null || { echo "jq not found (sudo apt install jq)" >&2; exit 1; }

repo="" chart="" key=""
while IFS='|' read -r t_alias t_repo t_chart t_key; do
  if [ "${want_repo}" = "${t_alias}" ] || [ "${want_repo}" = "${t_repo}" ]; then
    repo="${t_repo}" chart="${t_chart}" key="${t_key}"
  fi
done <<< "${TABLE}"
if [ -z "${repo}" ]; then
  echo "Refusing: ${want_repo} is not in this script's table." >&2
  usage
fi

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

REPO_ROOT="$(git rev-parse --show-toplevel)"
VALUES="${REPO_ROOT}/infra/charts/${chart}/values-local.yaml"

# 1. Index digest of the tag, then the index itself read BY that digest, so
#    both answers describe the same object even if the tag moves meanwhile.
#    (`--format '{{.Manifest.Digest}}'` is ignored by some buildx builds;
#    the JSON form works everywhere.)
digest="$(docker buildx imagetools inspect "${repo}:${tag}" --format '{{json .Manifest}}' | jq -r '.digest // empty')" || digest=""
[[ "${digest}" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "Could not resolve ${repo}:${tag} to an index digest." >&2; exit 1; }
docker buildx imagetools inspect --raw "${repo}@${digest}" > "${TMP}/index.json"
# The raw index must hash to its own digest (the registry served the real object).
[ "sha256:$(sha256sum < "${TMP}/index.json" | cut -d' ' -f1)" = "${digest}" ] \
  || { echo "The raw index of ${repo}@${digest} does not hash to its digest." >&2; exit 1; }
index="$(cat "${TMP}/index.json")"

# 2. It must be an index listing both platforms.
media="$(jq -r '.mediaType // empty' <<< "${index}")"
case "${media}" in
  application/vnd.oci.image.index.v1+json|application/vnd.docker.distribution.manifest.list.v2+json) ;;
  *) echo "Refusing: ${repo}:${tag} is not a multi-platform index (mediaType '${media}')." >&2; exit 1 ;;
esac
for arch in amd64 arm64; do
  if ! jq -e --arg a "${arch}" 'any(.manifests[]; .platform.os == "linux" and .platform.architecture == $a)' \
       <<< "${index}" >/dev/null; then
    echo "Refusing: the index of ${repo}:${tag} does not list linux/${arch} (D75)." >&2
    exit 1
  fi
done
echo "${repo}:${tag}"
echo "  index digest ${digest}, lists linux/amd64 + linux/arm64"

if [ ! -f "${VALUES}" ]; then
  echo "${VALUES#"${REPO_ROOT}"/} does not exist yet; nothing to edit." >&2
  [ "${dry_run}" -eq 1 ] && { echo "(dry run) Would set ${key}.image.digest to ${digest}."; exit 0; }
  exit 1
fi

# 3. Edit. Finds `<key>:` at column 0, then `image:` inside it, then the first
#    `digest:` inside that. Drops the two pin comment lines directly above the
#    digest line if present, and writes fresh ones.
line1="# ${repo}:${tag}, index lists linux/amd64 + linux/arm64."
line2="# Checked with \`docker buildx imagetools inspect\` on $(LC_ALL=C date '+%-d %b %Y')."

awk -v key="${key}" -v digest="${digest}" -v l1="${line1}" -v l2="${line2}" '
  function indent(s) { match(s, /^ */); return RLENGTH }
  function flush(   i) { for (i = 1; i <= n; i++) print held[i]; n = 0 }
  {
    if ($0 ~ "^" key ":[[:space:]]*$") { inkey = 1; inimg = 0; keyind = 0 }
    else if (inkey && $0 ~ /^[^[:space:]#]/) { inkey = 0; inimg = 0 }

    if (inkey && !inimg && !done && $0 ~ /^[[:space:]]+image:[[:space:]]*$/) {
      inimg = 1; imgind = indent($0)
    } else if (inimg && $0 ~ /^[[:space:]]*[^[:space:]#]/ && indent($0) <= imgind) {
      inimg = 0
    }

    if (inimg && !done && $0 ~ /^[[:space:]]+digest:/) {
      # Drop held pin comments directly above, keep anything else held.
      while (n > 0 && (held[n] ~ /^[[:space:]]*# Checked with `docker buildx imagetools inspect` on / ||
                       held[n] ~ /^[[:space:]]*# .*, index lists linux\/amd64 \+ linux\/arm64\.$/)) n--
      flush()
      pad = sprintf("%*s", indent($0), "")
      print pad l1; print pad l2; print pad "digest: " digest
      done = 1; next
    }

    # Hold comment lines inside the image block until we know what follows.
    if (inimg && !done && $0 ~ /^[[:space:]]*#/) { held[++n] = $0; next }
    flush(); print
  }
  END { flush(); if (!done) exit 3 }
' "${VALUES}" > "${TMP}/new" || {
  echo "Could not find ${key}.image.digest in ${VALUES#"${REPO_ROOT}"/}." >&2; exit 1; }

# 4. Diff, then write unless this is a dry run.
rel="${VALUES#"${REPO_ROOT}"/}"
if diff -u --label "a/${rel}" --label "b/${rel}" "${VALUES}" "${TMP}/new"; then
  echo "No change to ${rel}."
  exit 0
fi
if [ "${dry_run}" -eq 1 ]; then
  echo "(dry run) ${rel} not written."
else
  cat "${TMP}/new" > "${VALUES}"
  echo "Wrote ${rel}. Review with git diff, then commit it yourself."
fi
