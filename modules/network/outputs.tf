output "vpc_id" {
  description = "VPC ID."
  value       = aws_vpc.this.id
}

output "vpc_cidr_block" {
  description = "VPC CIDR. Reference this in security group rules rather than repeating the literal."
  value       = aws_vpc.this.cidr_block
}

output "private_subnet_ids" {
  description = "Private subnet IDs. EKS nodes and RDS live here."
  value       = aws_subnet.private[*].id
}

output "public_subnet_ids" {
  description = "Public subnet IDs. Load balancers and NAT gateways live here."
  value       = aws_subnet.public[*].id
}

output "availability_zones" {
  description = "AZs this VPC spans."
  value       = local.azs
}

output "nat_gateway_public_ips" {
  description = "NAT gateway public addresses. These are the source IPs for outbound traffic — useful when a third party needs an allow-list."
  value       = aws_eip.nat[*].public_ip
}

output "interface_endpoint_ids" {
  description = "Interface endpoint IDs by service suffix."
  value       = { for k, v in aws_vpc_endpoint.interface : k => v.id }
}

output "s3_endpoint_id" {
  description = "S3 gateway endpoint ID. A bucket policy can require aws:SourceVpce equal to this to accept only in-VPC access."
  value       = aws_vpc_endpoint.s3.id
}
