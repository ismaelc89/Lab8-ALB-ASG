output "packer_subnet_id" {
  description = "The ID of the public subnet for Packer to use"
  value       = module.networking.public_subnet_ids[0]
}

output "packer_iam_profile_name" {
  description = "The IAM instance profile for Packer to use"
  value       = module.iam.iam_profile_name
}
