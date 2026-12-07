#!/usr/bin/env bash
# Makes a fresh demo key (plan 10.2 item 4, D364). Run it at the start of every
# session, in your own terminal, then share the key with the people who will
# press the console's buttons.
#
#   1. draws 12 characters from a 31-letter alphabet with no look-alikes
#      (no 0, o, 1, i, l), in three groups of four: xxxx-xxxx-xxxx, about
#      59 bits from Python's `secrets`;
#   2. writes it to ~/.fyp-demo-key, mode 600, through a temporary file in the
#      same folder and a rename, so the file is never half written and never
#      readable by anyone else;
#   3. prints it once.
#
# tunnel-up.sh copies the file into Secret experiment/demo-key. A tunnel that
# is already up keeps the old key until tunnel-down.sh and tunnel-up.sh run
# again.
#
# Exit: 0 written; 1 failed (nothing changed); 2 usage.
# Usage: infra/scripts/demo-key.sh new
set -euo pipefail

[[ $# -eq 1 && "$1" == new ]] || { echo "usage: $0 new" >&2; exit 2; }
command -v python3 >/dev/null || { echo "ERROR: python3 not found on PATH; nothing changed" >&2; exit 1; }

KEY_FILE="${HOME}/.fyp-demo-key"
key="$(python3 -I -c '
import secrets
a = "abcdefghjkmnpqrstuvwxyz23456789"
print("-".join("".join(secrets.choice(a) for _ in range(4)) for _ in range(3)))')"
[[ "${key}" =~ ^[a-z2-9]{4}-[a-z2-9]{4}-[a-z2-9]{4}$ ]] \
  || { echo "ERROR: key generation failed; nothing changed" >&2; exit 1; }

umask 077
tmp="$(mktemp "${KEY_FILE}.XXXXXX")" || { echo "ERROR: cannot write next to ${KEY_FILE}; nothing changed" >&2; exit 1; }
trap 'rm -f -- "${tmp}"' EXIT
printf '%s\n' "${key}" > "${tmp}"
chmod 600 "${tmp}"
mv -f -- "${tmp}" "${KEY_FILE}"
trap - EXIT

echo "New demo key, shown once (also in ${KEY_FILE}, mode 600):"
echo "  ${key}"
echo "If a tunnel is already up, its Secret still holds the old key: run tunnel-down.sh and tunnel-up.sh again."
