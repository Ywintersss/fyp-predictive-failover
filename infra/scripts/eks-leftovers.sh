#!/usr/bin/env bash
# Read-only check that nothing billable is left in the lab account's region
# (brief P5-S1 4.10). Counts and lists:
#
#   1. EKS clusters
#   2. EC2 instances in any state except terminated
#   3. EBS volumes, all of them (the lab account holds nothing else)
#   4. NAT gateways not in state deleted
#   5. Elastic IPs
#   6. load balancers (elbv2 and classic elb)
#   7. network interfaces in the fyp VPC (tag Name=fyp), if that VPC exists
#
# Right after a destroy a NAT gateway or an ENI may still be deleting, so a
# finding is retried every 15 s for up to 5 min before it is reported.
#
# Prints one line per kind, then LEFTOVERS: NONE (exit 0) or LEFTOVERS: FOUND
# (exit 1). Makes only describe/list calls; safe to run at any time.
#
# Usage (from anywhere inside the repo):
#   infra/scripts/eks-leftovers.sh
set -euo pipefail

# shellcheck source=SCRIPTDIR/lib/aws-lab.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/aws-lab.sh"

RETRY_S="${LEFTOVERS_RETRY_S:-300}"   # override only in tests
EVERY_S="${LEFTOVERS_EVERY_S:-15}"

need_tools aws jq
lab_guard

# Each probe prints a JSON array of IDs.
# shellcheck disable=SC2016  # backticks in --query are JMESPath literals, not shell expansions
probe() { # kind
  case "$1" in
    eks)       aws eks list-clusters --query 'clusters' --output json ;;
    ec2)       aws ec2 describe-instances \
                 --filters Name=instance-state-name,Values=pending,running,shutting-down,stopping,stopped \
                 --query 'Reservations[].Instances[].InstanceId' --output json ;;
    ebs)       aws ec2 describe-volumes --query 'Volumes[].VolumeId' --output json ;;
    nat)       aws ec2 describe-nat-gateways --query 'NatGateways[?State!=`deleted`].NatGatewayId' --output json ;;
    eip)       aws ec2 describe-addresses --query 'Addresses[].AllocationId' --output json ;;
    elbv2)     aws elbv2 describe-load-balancers --query 'LoadBalancers[].LoadBalancerArn' --output json ;;
    elb)       aws elb describe-load-balancers --query 'LoadBalancerDescriptions[].LoadBalancerName' --output json ;;
    eni)
      local vpcs
      vpcs="$(aws ec2 describe-vpcs --filters Name=tag:Name,Values=fyp --query 'Vpcs[].VpcId' --output text)"
      if [[ -z "${vpcs}" || "${vpcs}" == None ]]; then
        echo '[]'
      else
        aws ec2 describe-network-interfaces --filters "Name=vpc-id,Values=${vpcs// /,}" \
          --query 'NetworkInterfaces[].NetworkInterfaceId' --output json
      fi ;;
  esac
}

KINDS=(eks ec2 ebs nat eip elbv2 elb eni)
declare -A LABEL=(
  [eks]="EKS clusters"
  [ec2]="EC2 instances (not terminated)"
  [ebs]="EBS volumes"
  [nat]="NAT gateways (not deleted)"
  [eip]="Elastic IPs"
  [elbv2]="load balancers (elbv2)"
  [elb]="load balancers (classic elb)"
  [eni]="network interfaces in the fyp VPC"
)

check_all() { # fills COUNT and IDS; returns 0 when everything is empty
  local k out total=0
  for k in "${KINDS[@]}"; do
    out="$(probe "${k}")" || die "aws call for ${LABEL[${k}]} failed"
    COUNT[${k}]="$(jq 'length' <<< "${out}")"
    IDS[${k}]="$(jq -r 'join(" ")' <<< "${out}")"
    total=$(( total + COUNT[${k}] ))
  done
  [[ "${total}" -eq 0 ]]
}

declare -A COUNT IDS
t0="$(mono_ns)"
until check_all; do
  now="$(mono_ns)"
  (( (now - t0) / 1000000000 < RETRY_S )) || break
  found=""
  for k in "${KINDS[@]}"; do
    [[ "${COUNT[${k}]}" -eq 0 ]] || found+=" ${k}=${COUNT[${k}]}"
  done
  echo "still present:${found}; retrying in ${EVERY_S} s (+$(secs "${t0}" "${now}") s of ${RETRY_S} s)"
  sleep "${EVERY_S}"
done

echo "Region ${LAB_REGION}, account ${LAB_ACCOUNT_ID}, $(date -u +%FT%TZ):"
total=0
for k in "${KINDS[@]}"; do
  printf '  %-36s %s%s\n' "${LABEL[${k}]}" "${COUNT[${k}]}" "${IDS[${k}]:+  ${IDS[${k}]}}"
  total=$(( total + COUNT[${k}] ))
done
if [[ "${total}" -eq 0 ]]; then
  echo "LEFTOVERS: NONE"
  exit 0
fi
echo "LEFTOVERS: FOUND"
exit 1
