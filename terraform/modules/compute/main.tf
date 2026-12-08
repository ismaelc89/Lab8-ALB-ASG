resource "aws_launch_template" "python_server" {
  name_prefix   = "${var.environment}-python-server-"
  image_id      = data.aws_ami.amazon_ami.id
  instance_type = var.instance_type

  iam_instance_profile {
    name = var.iam_instance_profile_name
  }

  network_interfaces {
    associate_public_ip_address = true
    security_groups             = [var.ec2_sg_id]
  }

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }

  user_data = base64encode(<<-EOF
  #!/bin/bash
  set -euxo pipefail

  dnf update -y
  dnf install -y python3 python3-pip

  id kronia >/dev/null 2>&1 || \
  useradd --system --home-dir /opt/app --shell /sbin/nologin kronia

  install -d -o kronia -g kronia /opt/app

  cat > /opt/app/app.py <<'PYEOF'
  ${file("${path.root}/../app/app.py")}
  PYEOF

  cat > /opt/app/requirements.txt <<'REQEOF'
  ${file("${path.root}/../app/requirements.txt")}
  REQEOF

  chown -R kronia:kronia /opt/app
  python3 -m venv /opt/app/venv
  /opt/app/venv/bin/pip install -r /opt/app/requirements.txt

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

  systemctl daemon-reload
  systemctl enable --now kronia
  EOF
  )

  tags = {
    Name        = "${var.environment}-web-server"
    Environment = var.environment
  }
}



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

resource "aws_autoscaling_group" "python_asg" {
  desired_capacity          = 2
  max_size                  = 3
  min_size                  = 1
  vpc_zone_identifier       = var.public_subnet_ids
  target_group_arns         = [var.target_group_arn]
  health_check_type         = "ELB"
  health_check_grace_period = 600

  launch_template {
    id      = aws_launch_template.python_server.id
    version = aws_launch_template.python_server.latest_version
  }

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
