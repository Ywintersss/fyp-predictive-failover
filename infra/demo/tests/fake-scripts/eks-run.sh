#!/usr/bin/env bash
# Fake eks-run.sh: prints eks-run.sh's header lines, then runs the script.
echo "call eks-run.sh $1" >> "${FAKE_CALLS:-/dev/null}"
echo "AWS: account 000000000000, profile fyp-lab, region us-east-1"
echo "eks-run.sh: $1"
s="$1"; shift
export FYP_TARGET=eks
exec "$(dirname "$0")/${s}" "$@"
