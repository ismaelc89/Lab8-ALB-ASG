# The root module wires the infrastructure layers together through their outputs.
# Terraform uses these references to determine which resources must exist first.
module "networking" {
  source = "./modules/networking"
}

# Security groups are created in the VPC returned by the networking module.
module "security_group" {
  source = "./modules/security_group"
  vpc_id = module.networking.vpc_id
}

# EC2 instances use the public subnets, instance profile, security group, and ALB target group.
module "compute" {
  source                    = "./modules/compute"
  public_subnet_ids         = module.networking.public_subnet_ids
  ec2_sg_id                 = module.security_group.ec2_sg_id
  iam_instance_profile_name = module.iam.iam_profile_name
  target_group_arn          = module.alb.target_group_arn
  ami_id                    = var.app_ami_id
}

# The instance profile lets EC2 assume the role that grants Systems Manager access.
module "iam" {
  source = "./modules/iam"
}

# The ALB shares the VPC and public subnets with the compute module.
module "alb" {
  source     = "./modules/alb"
  alb_sg_id  = module.security_group.alb_sg_id
  subnet_ids = module.networking.public_subnet_ids
  vpc_id     = module.networking.vpc_id
}
