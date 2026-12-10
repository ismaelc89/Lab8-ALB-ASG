packer {
  required_plugins {
    amazon = {
      source  = "github.com/hashicorp/amazon"
      version = "1.8.4"
    }
    ansible = {
      source  = "github.com/hashicorp/ansible"
      version = "1.1.6"
    }
  }
}

variable "aws_region" {
  type    = string
  default = "us-east-1"
}

variable "build_subnet_id" {
  type        = string
  description = "Public subnet for the temporary Packer builder"
}

variable "iam_instance_profile_name" {
  type        = string
  description = "Instance profile that gives the builder SSM permissions"
}

source "amazon-ebs" "al2023_webapp" {
  region        = var.aws_region
  instance_type = "t3.micro"
  ami_name      = "lab8-al2023-webapp-{{timestamp}}"

  # Find the latest Amazon Linux 2023 x86_64 EBS image in this region.
  source_ami_filter {
    filters = {
      name                = "al2023-ami-2023.*-x86_64"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }

    owners      = ["amazon"]
    most_recent = true
  }

  # Launch the builder in the public subnet so it can reach SSM and package repositories.
  subnet_id                   = var.build_subnet_id
  associate_public_ip_address = true

  # The instance profile is for the EC2 builder; these settings let Packer connect via SSM.
  iam_instance_profile = var.iam_instance_profile_name
  communicator         = "ssh"
  ssh_interface        = "session_manager"
  ssh_username         = "ec2-user"
}

build {
  sources = ["source.amazon-ebs.al2023_webapp"]

  # Ansible playbook that runs webapp role
  provisioner "ansible" {
    playbook_file = "ansible/site.yml"
    use_proxy     = false

    ansible_env_vars = [
      "AWS_DEFAULT_REGION=us-east-1"
    ]

    inventory_file_template = "{{ .HostAlias }} ansible_host={{ .ID }} ansible_user={{ .User }} ansible_ssh_common_args='-o StrictHostKeyChecking=no -o ProxyCommand=\"sh -c \\\"aws ssm start-session --target %h --document-name AWS-StartSSHSession --parameters portNumber=%p\\\"\"'\n"
  }
}
