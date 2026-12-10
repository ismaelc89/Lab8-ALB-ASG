# Print the public entry point after an apply so the app can be opened in a browser.
output "alb_dns_name" {
  description = "The DNS name of the ALB"
  value       = module.alb.alb_dns_name
}
