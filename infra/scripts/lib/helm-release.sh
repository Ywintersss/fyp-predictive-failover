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
