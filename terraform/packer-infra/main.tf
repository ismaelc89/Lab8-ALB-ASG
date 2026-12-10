module "networking" {
  source = "../modules/networking"
}

module "iam" {
  source      = "../modules/iam"
  environment = "lab8-packer"
}
