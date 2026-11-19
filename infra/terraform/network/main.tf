resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "fyp"
  }
}

# Three private subnets, a /20 each, one per zone. The nodes live here (D214).
resource "aws_subnet" "private" {
  for_each = { for i, zone in var.zones : zone => i }

  vpc_id            = aws_vpc.this.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 4, each.value)
  availability_zone = each.key

  tags = {
    Name                              = "fyp-private-${each.key}"
    "kubernetes.io/role/internal-elb" = "1"
  }
}

# One public subnet, for the NAT gateway only (created by the cluster root).
resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.this.id
  cidr_block              = cidrsubnet(var.vpc_cidr, 8, 48)
  availability_zone       = var.zones[0]
  map_public_ip_on_launch = false

  tags = {
    Name                     = "fyp-public-${var.zones[0]}"
    "kubernetes.io/role/elb" = "1"
  }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = "fyp"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = "fyp-public"
  }
}

resource "aws_route" "public_default" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# One private route table for all three private subnets, with no default
# route here: the cluster root adds 0.0.0.0/0 to its NAT gateway, so the NAT
# (which costs money) lives and dies with the cluster.
resource "aws_route_table" "private" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = "fyp-private"
  }
}

resource "aws_route_table_association" "private" {
  for_each = aws_subnet.private

  subnet_id      = each.value.id
  route_table_id = aws_route_table.private.id
}
