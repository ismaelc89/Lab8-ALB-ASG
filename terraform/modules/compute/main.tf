# Fetch the most recent matching AMI owned by this account.
data "aws_ami" "webapp" {
  most_recent = true
  owners      = ["self"]

  filter {
    name   = "name"
    values = ["lab8-al2023-webapp-*"]
  }

  filter {
    name   = "state"
    values = ["available"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

# The launch template defines the AMI, size, networking and role
resource "aws_launch_template" "python_server" {
  name_prefix   = "${var.environment}-python-server-"
  image_id      = data.aws_ami.webapp.id
  instance_type = var.instance_type

  iam_instance_profile {
    # Attach the SSM profile so operators can manage instances without opening SSH.
    name = var.iam_instance_profile_name
  }

  network_interfaces {
    # Public IPs allow package downloads without a NAT Gateway; inbound app access stays SG-limited.
    associate_public_ip_address = true
    security_groups             = [var.ec2_sg_id]
  }

  metadata_options {
    http_endpoint = "enabled"
    # Require IMDSv2 token-based requests to the instance metadata service.
    http_tokens = "required"
  }

  tags = {
    Name        = "${var.environment}-web-server"
    Environment = var.environment
  }
}

# Keep the requested number of instances across the public subnets and register them with the ALB.
resource "aws_autoscaling_group" "python_asg" {
  # Keep two instances by default and allow the group to recover to one or scale up to three.
  desired_capacity          = 2
  max_size                  = 3
  min_size                  = 1
  vpc_zone_identifier       = var.public_subnet_ids
  target_group_arns         = [var.target_group_arn]
  health_check_type         = "ELB"
  health_check_grace_period = 600

  launch_template {
    id = aws_launch_template.python_server.id
    # Use the newest launch-template revision when Terraform updates instance settings or user data.
    version = aws_launch_template.python_server.latest_version
  }

  # Gradually replace instances after launch-template changes instead of replacing all at once.
  instance_refresh {
    strategy = "Rolling"
  }

  tag {
    key                 = "Name"
    value               = "${var.environment}-web-server"
    propagate_at_launch = true
  }

  tag {
    key                 = "Environment"
    value               = var.environment
    propagate_at_launch = true
  }
}
