resource "aws_cloudwatch_metric_alarm" "unhealthy_targets" {
  alarm_name          = "lab8-unhealthy-targets"
  alarm_description   = "One or more application targets are unhealthy"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "UnHealthyHostCount"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  treat_missing_data  = "notBreaching"

  dimensions = {
    LoadBalancer = var.alb_arn_suffix
    TargetGroup  = var.target_group_arn_suffix
  }

  alarm_actions = [aws_sns_topic.alerts.arn]
  ok_actions    = [aws_sns_topic.alerts.arn]

}

resource "aws_sns_topic" "alerts" {
  name = "lab8-monitoring-alerts"
}

resource "aws_sns_topic_subscription" "email" {
  count     = nonsensitive(var.alert_email != "") ? 1 : 0
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# locals for dashboard
locals {
  target_dimensions = [
    "LoadBalancer", var.alb_arn_suffix,
    "TargetGroup", var.target_group_arn_suffix
  ]
}

# C
resource "aws_cloudwatch_dashboard" "webapp" {
  dashboard_name = "lab8-webapp"

  dashboard_body = jsonencode({
    widgets = [
      {
        type   = "metric"
        x      = 0
        y      = 0
        width  = 12
        height = 6

        properties = {
          title  = "Target health"
          region = "us-east-1"
          period = 60
          metrics = [
            concat(["AWS/ApplicationELB", "HealthyHostCount"], local.target_dimensions, [{ stat = "Minimum" }]),
            concat(["AWS/ApplicationELB", "UnHealthyHostCount"], local.target_dimensions, [{ stat = "Maximum" }])
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 0
        width  = 12
        height = 6

        properties = {
          title  = "Application 5xx errors"
          region = "us-east-1"
          period = 60
          stat   = "Sum"
          metrics = [
            concat(["AWS/ApplicationELB", "HTTPCode_Target_5XX_Count"], local.target_dimensions)
          ]
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 6
        width  = 12
        height = 6

        properties = {
          title  = "Request count"
          region = "us-east-1"
          period = 60
          stat   = "Sum"
          metrics = [
            ["AWS/ApplicationELB", "RequestCount", "LoadBalancer", var.alb_arn_suffix]
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 6
        width  = 12
        height = 6

        properties = {
          title  = "Target response time p95"
          region = "us-east-1"
          period = 60
          stat   = "p95"
          metrics = [
            concat(["AWS/ApplicationELB", "TargetResponseTime"], local.target_dimensions)
          ]
        }
      }
    ]
  })
}

# App 5xx alarm
resource "aws_cloudwatch_metric_alarm" "application_5xx" {
  alarm_name          = "lab8-application-5xx"
  alarm_description   = "Application targets returned HTTP 5xx errors"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HTTPCode_Target_5XX_Count"
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 2
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  treat_missing_data  = "notBreaching"

  dimensions = {
    LoadBalancer = var.alb_arn_suffix
    TargetGroup  = var.target_group_arn_suffix
  }

  alarm_actions = [aws_sns_topic.alerts.arn]
  ok_actions    = [aws_sns_topic.alerts.arn]
}

# High response alarm
resource "aws_cloudwatch_metric_alarm" "high_response_time" {
  alarm_name          = "lab8-high-response-time"
  alarm_description   = "95th percentile target response time is above two seconds"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "TargetResponseTime"
  extended_statistic  = "p95"
  period              = 60
  evaluation_periods  = 2
  comparison_operator = "GreaterThanThreshold"
  threshold           = 2
  treat_missing_data  = "notBreaching"

  dimensions = {
    LoadBalancer = var.alb_arn_suffix
    TargetGroup  = var.target_group_arn_suffix
  }

  alarm_actions = [aws_sns_topic.alerts.arn]
  ok_actions    = [aws_sns_topic.alerts.arn]
}
