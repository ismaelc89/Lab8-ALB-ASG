variable "environment" {
  description = "The environment for the resources"
  type        = string
  default     = "lab8"
}

variable "alb_sg_id" {
  description = "The ID of the ALB security group"
  type        = string
}

variable "subnet_ids" {
  description = "The IDs of the public subnets"
  type        = list(string)
}

variable "vpc_id" {
  description = "The ID of the VPC"
  type        = string
}
