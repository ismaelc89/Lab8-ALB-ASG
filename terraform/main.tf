module "networking" {
  source = "./modules/networking"
}

module "security_group" {
  source = "./modules/security_group"
  vpc_id = module.networking.vpc_id
}

module "compute" {
  source                    = "./modules/compute"
  vpc_id                    = module.networking.vpc_id
  public_subnet_ids         = module.networking.public_subnet_ids
  alb_sg_id                 = module.security_group.alb_sg_id
  ec2_sg_id                 = module.security_group.ec2_sg_id
  iam_instance_profile_name = module.iam.iam_profile_name
  target_group_arn          = module.alb.target_group_arn
}

module "iam" {
  source = "./modules/iam"
}

module "alb" {
  source     = "./modules/alb"
  alb_sg_id  = module.security_group.alb_sg_id
  subnet_ids = module.networking.public_subnet_ids
  vpc_id     = module.networking.vpc_id
}
