variable "environment" {
  description = "The environment for the resources"
  type        = string
  default     = "lab8"
}

variable "vpc_id" {
  description = "The ID of the VPC"
  type        = string
}
