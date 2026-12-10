# The ALB security group is the public-facing network boundary for HTTP requests.
resource "aws_security_group" "alb_sg" {
  name        = "${var.environment}-alb-sg"
  description = "Security group for the ALB"
  vpc_id      = var.vpc_id

  tags = {
    Name        = "${var.environment}-alb-sg"
    Environment = var.environment
  }
}

# Allow browser traffic to reach the ALB listener on HTTP port 80.
resource "aws_vpc_security_group_ingress_rule" "alb_ingress_http" {
  security_group_id = aws_security_group.alb_sg.id
  from_port         = 80
  to_port           = 80
  ip_protocol       = "tcp"
  cidr_ipv4         = "0.0.0.0/0"
  description       = "Allow HTTP traffic from anywhere"
}

# Permit the ALB to forward app traffic to EC2 on port 8080.
resource "aws_vpc_security_group_egress_rule" "alb_egress_http" {
  security_group_id            = aws_security_group.alb_sg.id
  from_port                    = 8080
  to_port                      = 8080
  ip_protocol                  = "tcp"
  referenced_security_group_id = aws_security_group.ec2_sg.id
  description                  = "Allow HTTP traffic to EC2 instances"
}

# EC2 uses a separate group so its app port can be restricted to ALB-originated traffic.
resource "aws_security_group" "ec2_sg" {
  name        = "${var.environment}-ec2-sg"
  description = "Security group for the EC2 instances"
  vpc_id      = var.vpc_id

  tags = {
    Name        = "${var.environment}-ec2-sg"
    Environment = var.environment
  }
}

# Do not expose port 8080 directly to the internet; accept it only from the ALB group.
resource "aws_vpc_security_group_ingress_rule" "ec2_ingress_http" {
  security_group_id            = aws_security_group.ec2_sg.id
  referenced_security_group_id = aws_security_group.alb_sg.id
  from_port                    = 8080
  to_port                      = 8080
  ip_protocol                  = "tcp"
  description                  = "Allow HTTP traffic from the ALB"
}

# Outbound HTTP lets instance boot scripts reach package repositories that use port 80.
resource "aws_vpc_security_group_egress_rule" "ec2_egress_http" {
  security_group_id = aws_security_group.ec2_sg.id
  from_port         = 80
  to_port           = 80
  ip_protocol       = "tcp"
  cidr_ipv4         = "0.0.0.0/0"
  description       = "Allow HTTP traffic to anywhere"
}

# Outbound HTTPS is used for package downloads and Systems Manager communication.
resource "aws_vpc_security_group_egress_rule" "ec2_egress_https" {
  security_group_id = aws_security_group.ec2_sg.id
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
  cidr_ipv4         = "0.0.0.0/0"
  description       = "Allow HTTPS traffic to anywhere"
}
