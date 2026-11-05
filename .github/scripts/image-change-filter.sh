#!/usr/bin/env bash
# Decides whether a push needs a new image built from <dir> (D87 skip rule).
# Used by every image workflow (patroni, pgbouncer, loadgen).
#
# Usage: image-change-filter.sh <before-sha> <after-sha> <dir>
#   before-sha  where main pointed before the push (github.event.before)
#   after-sha   the pushed commit (GITHUB_SHA)
#   dir         the image build context, e.g. infra/images/patroni
#
# Prints exactly one word on stdout: "build" or "skip".
# Prints one reason per line on stderr, for the job summary.
#
# Rule: when unsure, build. A false build costs CI minutes; a false skip
# leaves the registry without a real change.
#   - Full-line comments, blank lines and trailing whitespace are cosmetic.
#   - Dockerfile parser directives (# syntax=, # escape=, # check=) and a
#     shebang on line 1 are NOT cosmetic.
#   - Inline comments are never stripped (a # inside a string is not a comment).
#   - *.md files are cosmetic (they never enter the image).
#   - Added, deleted or chmod-changed files always build.
#
# Try it locally:  .github/scripts/image-change-filter.sh HEAD~1 HEAD infra/images/patroni
set -euo pipefail

if [ "$#" -ne 3 ]; then
  echo "usage: $0 <before-sha> <after-sha> <dir>" >&2
  exit 2
fi
before=$1 after=$2 dir=${3%/}

build() { echo "$1" >&2; echo build; exit 0; }

# A push that created the branch has no "before"; GitHub sends 40 zeros.
if [[ -z "$before" || "$before" =~ ^0+$ ]]; then
  build "no previous commit to compare with (first push)"
fi
# After a force push the old commit may be missing from history.
if ! git cat-file -e "${before}^{commit}" 2>/dev/null; then
  build "previous commit ${before} is not in history (force push?)"
fi

# Remove what cannot change the image. Order matters: trailing whitespace
# goes first so whitespace-only lines become empty and are deleted.
normalise() {
  sed -E \
    -e 's/[[:space:]]+$//' \
    -e '1{/^#!/b' -e '}' \
    -e '/^[[:space:]]*#[[:space:]]*(syntax|escape|check)[[:space:]]*=/Ib' \
    -e '/^[[:space:]]*#/d' \
    -e '/^$/d'
}

mode_of() { git ls-tree "$1" -- "$2" | awk '{print $1}'; }

changed=0
real=0
while IFS=$'\t' read -r status path; do
  [ -n "$path" ] || continue
  changed=$((changed + 1))
  case "$path" in
    *.md)
      echo "cosmetic: $path (Markdown)" >&2
      continue ;;
  esac
  case "$status" in
    M) ;;
    *) echo "real: $path (status $status)" >&2; real=1; continue ;;
  esac
  if [ "$(mode_of "$before" "$path")" != "$(mode_of "$after" "$path")" ]; then
    echo "real: $path (file mode changed)" >&2; real=1; continue
  fi
  if diff -q <(git show "${before}:${path}" | normalise) \
             <(git show "${after}:${path}" | normalise) >/dev/null; then
    echo "cosmetic: $path (comments or whitespace only)" >&2
  else
    echo "real: $path (content changed)" >&2; real=1
  fi
done < <(git diff --no-renames --name-status "$before" "$after" -- "$dir")

if [ "$changed" -eq 0 ]; then
  echo "no net change under $dir between the two commits" >&2
  echo skip
elif [ "$real" -eq 1 ]; then
  echo build
else
  echo skip
fi
