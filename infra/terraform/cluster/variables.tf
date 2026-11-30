# Every key of env/lab.tfvars.json is declared here, so -var-file gives no
# undeclared-variable warnings (brief 4.2 item 3). This root uses only some.
# The same declarations are in ../network/variables.tf; keep the two in step.

variable "aws_profile" {
  description = "AWS CLI profile holding the Learner Lab credentials (fyp-lab)."
  type        = string
}

variable "region" {
  description = "AWS region (D212)."
  type        = string
}

variable "lab_account_id" {
  description = "The Learner Lab account. The provider refuses any other (allowed_account_ids)."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.lab_account_id))
    error_message = "lab_account_id must be 12 digits."
  }
}

variable "cluster_name" {
  description = "EKS cluster name."
  type        = string
}

variable "kubernetes_version" {
  description = "EKS Kubernetes version (D60)."
  type        = string
}

variable "cluster_role_name" {
  description = "Existing IAM role for the EKS control plane (Learner Lab cannot create roles)."
  type        = string
}

variable "node_role_name" {
  description = "Existing IAM role for the nodes (Learner Lab cannot create roles)."
  type        = string
}

variable "zones" {
  description = "Three availability zone names; zones[0] also holds the public subnet, the NAT gateway and the instruments and workload nodes."
  type        = list(string)

  validation {
    condition     = length(var.zones) == 3 && length(distinct(var.zones)) == 3
    error_message = "zones must hold three different zone names."
  }
}

variable "instance_type" {
  description = "Instance type of every node (Graviton, D75)."
  type        = string
}

variable "ami_type" {
  description = "EKS managed node group AMI type."
  type        = string
}

variable "node_release_version" {
  description = "EKS managed node group AMI release version (OQ71): pins the node image, so every session's nodes boot the same AL2023 build. Format <kubernetes version>-<yyyymmdd>, as in the EKS AMI release notes."
  type        = string

  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+-[0-9]{8}$", var.node_release_version))
    error_message = "node_release_version must look like 1.36.5-20261119."
  }
}

variable "vpc_cidr" {
  description = "VPC CIDR block."
  type        = string
}

variable "addon_versions" {
  description = "EKS add-on versions by add-on name: vpc-cni, kube-proxy, coredns (no aws-ebs-csi-driver, brief correction 13)."
  type        = map(string)

  validation {
    condition     = toset(keys(var.addon_versions)) == toset(["vpc-cni", "kube-proxy", "coredns"])
    error_message = "addon_versions must hold exactly vpc-cni, kube-proxy and coredns."
  }
}
