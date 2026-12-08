variable "vpc_id" {
  description = "The ID of the VPC"
  type        = string
}

variable "alb_sg_id" {
  description = "The ID of the ALB security group"
  type        = string
}

variable "ec2_sg_id" {
  description = "The ID of the EC2 security group"
  type        = string
}

variable "public_subnet_ids" {
  description = "The IDs of the public subnets"
  type        = list(string)
}

variable "environment" {
  description = "The environment for the resources"
  type        = string
  default     = "lab8"
}

variable "instance_type" {
  description = "The instance type for the EC2 instances"
  type        = string
  default     = "t3.micro"
}

variable "iam_instance_profile_name" {
  description = "The IAM instance profile for EC2 instances"
  type        = string
}
variable "target_group_arn" {
  description = "The ARN of the target group"
  type        = string
}
