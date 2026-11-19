# The network root's outputs. The bucket name is built from lab_account_id,
# like the scripts' -backend-config (brief Section 8 correction 1).
data "terraform_remote_state" "network" {
  backend = "s3"

  config = {
    bucket  = "fyp-tfstate-${var.lab_account_id}"
    key     = "network/terraform.tfstate"
    region  = var.region
    profile = var.aws_profile
  }
}

# Existing roles only. No aws_iam_* resource anywhere: Learner Lab refuses
# role creation (brief Section 7 mistake 2).
data "aws_iam_role" "cluster" {
  name = var.cluster_role_name
}

data "aws_iam_role" "node" {
  name = var.node_role_name
}

locals {
  net = data.terraform_remote_state.network.outputs

  # D216: five groups of one node. db-a/b/c carry no taint, so Patroni and
  # etcd (no placement keys, D83) can land only there; instruments and
  # workload are tainted fyp.io/role=<role>:NoSchedule.
  node_groups = {
    "db-a"        = { role = "db", zone = var.zones[0], tainted = false }
    "db-b"        = { role = "db", zone = var.zones[1], tainted = false }
    "db-c"        = { role = "db", zone = var.zones[2], tainted = false }
    "instruments" = { role = "instruments", zone = var.zones[0], tainted = true }
    "workload"    = { role = "workload", zone = var.zones[0], tainted = true }
  }
}

# ---------------------------------------------------------------- NAT (D214)
# Lives with the cluster, so it is billed only while a cluster exists.
resource "aws_eip" "nat" {
  domain = "vpc"

  tags = {
    Name = "fyp-nat"
  }
}

resource "aws_nat_gateway" "this" {
  allocation_id = aws_eip.nat.id
  subnet_id     = local.net.public_subnet_id

  tags = {
    Name = "fyp"
  }
}

resource "aws_route" "private_default" {
  route_table_id         = local.net.private_route_table_id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this.id
}

# ---------------------------------------------------------------- cluster
resource "aws_eks_cluster" "this" {
  name     = var.cluster_name
  role_arn = data.aws_iam_role.cluster.arn
  version  = var.kubernetes_version

  # The add-ons are managed below as aws_eks_addon resources.
  bootstrap_self_managed_addons = false

  vpc_config {
    subnet_ids              = values(local.net.private_subnet_ids)
    endpoint_private_access = true
    # Open public endpoint (no public_access_cidrs): IAM-authenticated, one
    # session long. Recorded as a limitation.
    endpoint_public_access = true
  }

  # The lab role that creates the cluster becomes its admin.
  access_config {
    authentication_mode                         = "API"
    bootstrap_cluster_creator_admin_permissions = true
  }

  # No encryption_config (needs a KMS key) and no enabled_cluster_log_types
  # (creates a log group) (brief Section 7 mistake 2).

  depends_on = [aws_route.private_default]
}

# ---------------------------------------------------------------- add-ons
# No service_account_role_arn (no IRSA): each add-on uses the node role.
resource "aws_eks_addon" "before_nodes" {
  for_each = toset(["vpc-cni", "kube-proxy"])

  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = each.key
  addon_version               = var.addon_versions[each.key]
  resolve_conflicts_on_create = "OVERWRITE"
}

# CoreDNS and the EBS CSI controller are Deployments: they need nodes to
# become active.
resource "aws_eks_addon" "after_nodes" {
  for_each = toset(["coredns", "aws-ebs-csi-driver"])

  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = each.key
  addon_version               = var.addon_versions[each.key]
  resolve_conflicts_on_create = "OVERWRITE"

  depends_on = [aws_eks_node_group.this]
}

# ---------------------------------------------------------------- nodes
# Metadata options and instance tags only. No image_id (ami_type picks the
# AMI), no security groups (EKS then attaches its cluster security group,
# which lets the control plane reach pod ports), no network interfaces, no key
# pair. Hop limit 2 lets pods reach the node role's credentials through the
# metadata service; the EBS CSI controller needs that without IRSA.
resource "aws_launch_template" "node" {
  name_prefix = "${var.cluster_name}-node-"

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  tag_specifications {
    resource_type = "instance"

    tags = {
      Name      = "${var.cluster_name}-node"
      Project   = "fyp"
      ManagedBy = "terraform"
      Layer     = "cluster"
    }
  }
}

resource "aws_eks_node_group" "this" {
  for_each = local.node_groups

  cluster_name    = aws_eks_cluster.this.name
  node_group_name = each.key
  node_role_arn   = data.aws_iam_role.node.arn
  subnet_ids      = [local.net.private_subnet_ids[each.value.zone]]
  ami_type        = var.ami_type
  instance_types  = [var.instance_type]
  capacity_type   = "ON_DEMAND"

  # Nothing scales (brief Section 7 mistake 5).
  scaling_config {
    desired_size = 1
    min_size     = 1
    max_size     = 1
  }

  update_config {
    max_unavailable = 1
  }

  launch_template {
    id      = aws_launch_template.node.id
    version = aws_launch_template.node.latest_version
  }

  labels = {
    "fyp.io/role" = each.value.role
  }

  dynamic "taint" {
    for_each = each.value.tainted ? [each.value.role] : []

    content {
      key    = "fyp.io/role"
      value  = taint.value
      effect = "NO_SCHEDULE"
    }
  }

  depends_on = [
    aws_eks_addon.before_nodes,
    aws_route.private_default,
  ]
}
