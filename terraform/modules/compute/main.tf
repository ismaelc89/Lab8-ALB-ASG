# The launch template defines the AMI, size, networking, role, and startup script for each instance.
resource "aws_launch_template" "python_server" {
  name_prefix   = "${var.environment}-python-server-"
  image_id      = data.aws_ami.amazon_ami.id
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

  # Install and run the app during first boot; a new instance receives the same app configuration.
  user_data = base64encode(<<-EOF
  #!/bin/bash
  # Stop on errors, unset variables, or failed commands so startup problems are visible in cloud-init logs.
  set -euxo pipefail

  # Install OS updates and Python before creating the application environment.
  dnf update -y
  dnf install -y python3 python3-pip

  # Run the web process as a dedicated non-login system user instead of root.
  id kronia >/dev/null 2>&1 || \
  useradd --system --home-dir /opt/app --shell /sbin/nologin kronia

  install -d -o kronia -g kronia /opt/app

  # Copy the checked-in application and its pinned dependencies onto the instance.
  cat > /opt/app/app.py <<'PYEOF'
  ${file("${path.root}/../app/app.py")}
  PYEOF

  cat > /opt/app/requirements.txt <<'REQEOF'
  ${file("${path.root}/../app/requirements.txt")}
  REQEOF

  # Create an isolated Python environment and install the app's requirements into it.
  chown -R kronia:kronia /opt/app
  python3 -m venv /opt/app/venv
  /opt/app/venv/bin/pip install -r /opt/app/requirements.txt

  # Define a systemd service so the app starts on boot and can be restarted by systemd.
  cat > /etc/systemd/system/kronia.service <<'SVCEOF'
  [Unit]
  Description=Kronia demo app
  After=network-online.target
  Wants=network-online.target

  [Service]
  User=kronia
  Group=kronia
  WorkingDirectory=/opt/app
  ExecStart=/opt/app/venv/bin/uvicorn app:app --host 0.0.0.0 --port 8080
  Restart=on-failure

  [Install]
  WantedBy=multi-user.target
  SVCEOF

  # Register the service with systemd and start it immediately.
  systemctl daemon-reload
  systemctl enable --now kronia
  EOF
  )

  tags = {
    Name        = "${var.environment}-web-server"
    Environment = var.environment
  }
}

# Resolve the latest matching Amazon Linux 2023 x86_64 AMI instead of hard-coding an AMI ID.
data "aws_ami" "amazon_ami" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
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
