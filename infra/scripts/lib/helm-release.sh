# shellcheck shell=bash
# Helm release state for the install-only bootstraps (D176). Sourced, never
# run:
#
#   source "$(dirname "${BASH_SOURCE[0]}")/lib/helm-release.sh"
#
# The same behaviour as release_state and needs_install in
# bootstrap-local.sh:57-83 (brief P5-S2 4.5 item 1); bootstrap-local.sh keeps
# its own copy and is not changed. Self-contained: it prints its own errors
# and does not need the caller's die.

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  echo "helm-release.sh is a library: source it, do not run it." >&2
  exit 2
fi

# Prints a release's state: `absent`, or `.info.status` from `helm status -o json`
# (`deployed`, `failed`, `pending-install`, ...). Any other helm error stops
# the script, so an unreachable cluster is never mistaken for "not installed".
release_state() { # name namespace
  local out
  if out="$(helm status "$1" -n "$2" -o json 2>&1)"; then
    jq -r '.info.status' <<< "${out}"
  elif grep -q 'release: not found' <<< "${out}"; then
    echo absent
  else
    printf 'ERROR: %s\n' "could not read the state of release $1 in namespace $2: ${out}" >&2
    exit 1
  fi
}

# Installs a release when absent, skips it when deployed, stops otherwise (D176).
# Returns 0 when the caller should install, 1 when it should skip.
needs_install() { # name namespace
  local state
  # release_state runs in a subshell, so its exit only ends that subshell.
  state="$(release_state "$1" "$2")" || exit 1
  case "${state}" in
    absent)   return 0 ;;
    deployed) echo "Release $1 already deployed; skipping (never upgraded here; use helm upgrade on purpose)."; return 1 ;;
    *)
      printf 'ERROR: release %s in namespace %s is in state "%s", not deployed.\n' "$1" "$2" "${state}" >&2
      printf '  Inspect it:  helm status %s -n %s; helm history %s -n %s\n' "$1" "$2" "$1" "$2" >&2
      printf '  Remove it, if you decide to (this script never does):  helm uninstall %s -n %s\n' "$1" "$2" >&2
      exit 1 ;;
  esac
}

# Release check from the release Secrets' label table (D248; P5-S3 correction
# 53.2), never `helm list` or `helm status`, which download the release
# Secrets (about 600 KB for chaos-mesh) over the lab link. Up to 3 reads, 10 s
# apart. Prints the table and, per release, the status of its highest
# revision. Returns 0 when every release's highest revision is `deployed`,
# 1 when one is not, 2 when the table could not be read or is empty.
release_table_check() {
  local try out="" err ok=0
  err="$(mktemp)"
  for try in 1 2 3; do
    if out="$(kubectl get secrets -A -l owner=helm -L name,status,version --no-headers --request-timeout=30s 2> "${err}")"; then
      ok=1; break
    fi
    echo "release table read ${try}/3 failed: $(head -n 3 "${err}" | tr '\n' ' ')"
    if [[ "${try}" -lt 3 ]]; then sleep 10; fi
  done
  rm -f "${err}"
  if [[ "${ok}" -ne 1 ]]; then
    echo "RELEASES: UNKNOWN (the label table could not be read in 3 tries)"
    return 2
  fi
  # Columns: NAMESPACE NAME TYPE DATA AGE NAME(release) STATUS VERSION.
  # One line per release: namespace/name, highest revision, its status.
  local latest bad=0 n=0 key rev st
  latest="$(awk 'NF >= 8 && $8 ~ /^[0-9]+$/ {
      k = $1 "/" $6
      if (!(k in rev) || $8 + 0 > rev[k]) { rev[k] = $8 + 0; st[k] = $7 }
    }
    END { for (k in rev) print k, rev[k], st[k] }' <<< "${out}" | sort)"
  if [[ -z "${latest}" ]]; then
    echo "RELEASES: UNKNOWN (no release Secrets in the table)"
    return 2
  fi
  while read -r key rev st; do
    n=$((n + 1))
    printf '  %-32s revision %-3s %s\n' "${key}" "${rev}" "${st}"
    [[ "${st}" == deployed ]] || bad=$((bad + 1))
  done <<< "${latest}"
  if [[ "${bad}" -gt 0 ]]; then
    echo "RELEASES: ${bad} of ${n} not deployed"
    return 1
  fi
  echo "RELEASES: all ${n} deployed"
}
