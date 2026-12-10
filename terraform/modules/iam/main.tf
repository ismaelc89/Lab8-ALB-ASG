# EC2 is the trusted principal allowed to assume this role when an instance starts.
resource "aws_iam_role" "ec2_ssm" {
  name = "${var.environment}-ec2-ssm-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
      }
    ]
  })

  tags = {
    Name        = "${var.environment}-ec2-role"
    Environment = var.environment
  }
}

# Grant the role AWS's maintained permissions for SSM Agent registration and management.
resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.ec2_ssm.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# EC2 receives its IAM role through an instance profile attached in the launch template.
resource "aws_iam_instance_profile" "ec2_ssm" {
  name = "${var.environment}-ec2-ssm-profile"
  role = aws_iam_role.ec2_ssm.name

  # Ensure the SSM permissions are attached before the profile is made available to EC2.
  depends_on = [aws_iam_role_policy_attachment.ssm_core]

  tags = {
    Name        = "${var.environment}-ec2-ssm-profile"
    Environment = var.environment
  }
}
