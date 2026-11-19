output "vpc_id" {
  value = aws_vpc.this.id
}

output "vpc_cidr" {
  value = aws_vpc.this.cidr_block
}

output "private_subnet_ids" {
  description = "Private subnet ID by zone name."
  value       = { for zone, subnet in aws_subnet.private : zone => subnet.id }
}

output "public_subnet_id" {
  value = aws_subnet.public.id
}

output "private_route_table_id" {
  value = aws_route_table.private.id
}
