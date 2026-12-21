variable "alb_arn_suffix" {
  description = "ALB ARN suffix used by CloudWatch metrics"
  type        = string
}

variable "target_group_arn_suffix" {
  description = "Target group ARN suffix used by CloudWatch metrics"
  type        = string
}

variable "alert_email" {
  description = "Email address for monitoring notifications"
  type        = string
  default     = ""
  sensitive   = true
}
