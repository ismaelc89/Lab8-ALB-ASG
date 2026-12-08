output "iam_profile_name" {
  description = "The IAM instance profile for EC2 instances"
  value       = aws_iam_instance_profile.ec2_ssm.name
}
