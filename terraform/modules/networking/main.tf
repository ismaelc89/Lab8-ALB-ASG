# The VPC is the isolated network boundary shared by the ALB and EC2 instances.
resource "aws_vpc" "main" {
  cidr_block         = var.vpc_cidr
  enable_dns_support = true
  # DNS hostnames give instances DNS names within the VPC; this does not add an hourly charge.
  enable_dns_hostnames = true
  tags = {
    Name        = "main-vpc"
    Environment = var.environment
    Description = "Main VPC for the lab"
  }
}

# The subnets are placed in separate AZs that offer the selected t3.micro type.
# Public IP assignment and the route table below provide outbound internet access without NAT.
resource "aws_subnet" "public_a" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.subnet_cidr_a
  availability_zone       = local.t3_micro_azs[0]
  map_public_ip_on_launch = true
  tags = {
    Name        = "${var.environment}-public-subnet-a"
    Environment = var.environment
    Description = "Public subnet A for the lab"
  }
}

# Use a second subnet/AZ so the ALB and ASG can distribute capacity across AZs.
resource "aws_subnet" "public_b" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.subnet_cidr_b
  availability_zone       = local.t3_micro_azs[1]
  map_public_ip_on_launch = true
  tags = {
    Name        = "${var.environment}-public-subnet-b"
    Environment = var.environment
    Description = "Public subnet B for the lab"
  }
}

# The internet gateway is the VPC's connection to the public internet.
resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
  tags = {
    Name        = "${var.environment}-main-igw"
    Environment = var.environment
    Description = "Main Internet Gateway for the lab"
  }
}

# The default route sends internet-bound subnet traffic through the internet gateway.
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }
  tags = {
    Name        = "${var.environment}-public-rt"
    Environment = var.environment
    Description = "Public route table for the lab"
  }
}

# Associate each subnet with the shared public route table.
resource "aws_route_table_association" "public_a" {
  subnet_id      = aws_subnet.public_a.id
  route_table_id = aws_route_table.public.id
}

# Route-table associations are one-subnet-per-resource in Terraform.
resource "aws_route_table_association" "public_b" {
  subnet_id      = aws_subnet.public_b.id
  route_table_id = aws_route_table.public.id
}

# Query AZ offerings so the subnets use AZs that support the configured t3.micro type.
# The subnet resources select the first two AZs returned by this data source.
data "aws_ec2_instance_type_offerings" "t3_micro" {
  filter {
    name   = "instance-type"
    values = ["t3.micro"]
  }
  location_type = "availability-zone"
}

locals {
  t3_micro_azs = sort(data.aws_ec2_instance_type_offerings.t3_micro.locations)
}
