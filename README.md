# Lab 8: AWS ALB, Auto Scaling, Packer, and Ansible

This repository builds and deploys a small Python web application on AWS. Terraform provisions the application infrastructure, Packer creates a reusable Amazon Machine Image (AMI), and Ansible configures the application inside that image.

GitHub Actions validates pull requests, runs Terraform and Ansible checks, and posts a Terraform plan comment for same-repository pull requests. A separate workflow can be started manually to apply Terraform changes from `main`. GitHub authenticates to AWS with OIDC instead of stored AWS access keys.

> This is a learning and assessment project. The current deployment uses HTTP and public subnets for both the ALB and EC2 instances. See [Security design and current limitations](#security-design-and-current-limitations) before adapting it for production.

## Contents

- [Architecture](#architecture)
- [Repository layout](#repository-layout)
- [AWS resources](#aws-resources)
- [Application and image](#application-and-image)
- [Prerequisites](#prerequisites)
- [Build the AMI with Packer and Ansible](#build-the-ami-with-packer-and-ansible)
- [Deploy the application infrastructure](#deploy-the-application-infrastructure)
- [Test the deployment](#test-the-deployment)
- [Manage EC2 instances with Systems Manager](#manage-ec2-instances-with-systems-manager)
- [Destroy test infrastructure](#destroy-test-infrastructure)
- [Pull request CI and AWS authentication](#pull-request-ci-and-aws-authentication)
- [Manual CD workflow](#manual-cd-workflow)
- [Run checks locally](#run-checks-locally)
- [Security design and current limitations](#security-design-and-current-limitations)
- [Cost notes](#cost-notes)
- [Next steps](#next-steps)

## Architecture

```mermaid
flowchart TB
    U[Internet user] -->|HTTP :80| ALB[Public Application Load Balancer]
    subgraph VPC[One VPC in us-east-1]
      subgraph AZA[Availability Zone A]
        subgraph SA[Public subnet A]
          IA[EC2 instance in ASG]
        end
      end
      subgraph AZB[Availability Zone B]
        subgraph SB[Public subnet B]
          IB[EC2 instance in ASG]
        end
      end
      ALB -->|HTTP :8080| TG[Target group<br/>health check: /health]
      TG --> IA
      TG --> IB
      ASG[Auto Scaling Group<br/>desired 2, min 1, max 3] -. launches into .-> SA
      ASG -. launches into .-> SB
      IGW[Internet Gateway] --- SA
      IGW --- SB
      IA -. instance profile / SSM .-> SSM[AWS Systems Manager]
      IB -. instance profile / SSM .-> SSM
    end

    SRC[Amazon Linux 2023 base AMI] -->|Packer builder| BUILDER[Temporary EC2 builder]
    PLAY[Ansible webapp role] -->|installs app and service| BUILDER
    BUILDER -->|creates reusable image| AMI[Custom application AMI]
    AMI -->|newest matching AMI lookup| LT[Terraform launch template]
    LT --> ASG

    GH[GitHub Actions] -->|OIDC for PR plan| PLANROLE[Terraform plan role]
    GH -->|OIDC for manual apply| APPLYROLE[Terraform apply role]
    PLANROLE --> AWS[AWS APIs and Terraform state]
    APPLYROLE --> AWS
```

Terraform separates the application resources from the temporary Packer build prerequisites into two root configurations and two S3 state keys. The main Terraform root composes the VPC/networking, security groups, IAM, ALB, and compute modules. The Packer Terraform root creates a temporary public subnet and builder instance profile. The builder is temporary; Packer saves the configured machine as an AMI backed by EBS snapshots.

The main deployment uses two public subnets in separate Availability Zones. The ALB sends HTTP requests to healthy EC2 instances on port `8080`. The Auto Scaling Group has desired capacity `2`, a minimum of `1`, and a maximum of `3`. The page displays the responding instance ID, private IP, and Availability Zone.

## Repository layout

```text
.
├── .github/
│   ├── pull_request_template.md  # Questions and review checklist for pull requests
│   └── workflows/
│       ├── ci-validation.yaml    # PR checks and Terraform plan comment
│       └── terraform-apply.yaml  # Manually triggered Terraform apply from main
├── app/
│   ├── app.py                   # FastAPI demo application
│   └── requirements.txt         # Pinned Python dependencies
├── packer/
│   ├── amazon-linux-smoke.pkr.hcl # Packer AMI build template
│   └── ansible/
│       ├── site.yml             # Ansible entry playbook
│       └── roles/webapp/        # Application configuration role
└── terraform/
    ├── main.tf                  # Main application root module
    ├── provider.tf              # AWS provider and application S3 backend
    ├── outputs.tf               # ALB DNS output
    ├── packer-infra/            # Separate Terraform root/state for Packer prerequisites
    └── modules/
        ├── alb/                 # ALB, listener, target group, health check
        ├── compute/             # Launch template and Auto Scaling Group
        ├── iam/                 # EC2 SSM role and instance profile
        ├── networking/          # VPC, public subnets, gateway, routes
        └── security_group/      # ALB and EC2 traffic rules
```

## AWS resources

The main Terraform root provisions these resources in `us-east-1`:

| Component | Purpose |
| --- | --- |
| VPC (`10.0.0.0/16`) | Network boundary for the application. |
| Two public subnets (`10.0.1.0/24`, `10.0.2.0/24`) | Place the ALB and ASG instances in separate AZs that offer `t3.micro`. |
| Internet gateway and public route table | Route public subnet traffic to the internet, including outbound package downloads. |
| ALB security group | Accept HTTP on port `80` and send application traffic to the EC2 security group on port `8080`. |
| EC2 security group | Accept port `8080` only from the ALB security group. Allows outbound HTTP/HTTPS; has no inbound SSH rule. |
| Application Load Balancer | Public HTTP entry point that forwards requests to healthy targets. |
| Target group | Registers ASG instances on HTTP port `8080` and checks `GET /health`. |
| Launch template | Starts the newest available AMI in this account matching `lab8-al2023-webapp-*`, uses `t3.micro` by default, requires IMDSv2, and attaches the EC2 SSM instance profile. |
| Auto Scaling Group | Maintains configured EC2 capacity across the two public subnets and registers instances with the target group. |
| EC2 IAM role and instance profile | Gives the application instances `AmazonSSMManagedInstanceCore` permissions through an instance profile. |

The root configuration exports `alb_dns_name`. The S3 state bucket must exist before either Terraform root can initialize. The application and Packer infrastructure have separate backend keys, and both use S3 lock files (`use_lockfile = true`).

The compute module uses the `aws_ami` data source to query for the newest available x86_64 AMI owned by this account whose name matches `lab8-al2023-webapp-*`. Packer gives each image a timestamped name, allowing Terraform to find a newly built image without a manually maintained AMI ID variable.

## Application and image

The application is a FastAPI service served by Uvicorn:

- `GET /` returns a demo page with the instance ID, private IP, and Availability Zone. The app requests EC2 metadata using IMDSv2.
- `GET /health` returns `{"status":"ok"}` and is used for the ALB target group's health check.

Ansible configures the image with a generic Linux user/group and systemd service named `webapp`. It updates Amazon Linux packages, installs Python, copies the application into `/opt/app`, creates a virtual environment, installs the pinned requirements, installs the systemd unit, starts the service, and checks the local health endpoint. The service listens on `0.0.0.0:8080`.

This means the main Terraform launch template does not install Python or copy the app during every EC2 launch. Those setup steps are baked into the AMI. New ASG instances start from that preconfigured image, which shortens launch time and makes the instance configuration repeatable.

## Prerequisites

- An AWS account and AWS CLI credentials configured locally. Do not put AWS access keys in Terraform files or GitHub secrets.
- Permissions to create the lab's IAM, EC2, VPC, ELB, and Auto Scaling resources in `us-east-1`, and to access the S3 state bucket.
- Terraform CLI `1.17.2` (the version used by GitHub Actions).
- Packer CLI (the build was created with Packer `1.16.3`).
- Ansible and `ansible-lint` for local image provisioning and checks.
- AWS CLI Session Manager plugin; Packer connects to its temporary builder through Systems Manager.
- The pre-existing S3 backend bucket configured in both `terraform/provider.tf` and `terraform/packer-infra/provider.tf`. Change bucket/key settings for your own account before using this repository.

The GitHub Actions OIDC provider and plan/apply IAM roles are account setup items; this repository does not create them.

## Build the AMI with Packer and Ansible

Packer and Ansible have different responsibilities: Packer launches a temporary builder and captures its configured EBS volume as an AMI; Ansible installs and configures the software inside that builder. Packer runs the Ansible playbook as a provisioner, so you do not need to SSH into the temporary instance yourself.

### 1. Create temporary Packer prerequisites

From the repository root, initialize and inspect the separate Packer Terraform root:

```bash
terraform -chdir=terraform/packer-infra init
terraform -chdir=terraform/packer-infra plan
terraform -chdir=terraform/packer-infra apply
```

This root uses a different S3 state key from the application root. It creates the network and the IAM instance profile that let Packer's temporary builder register with SSM. Retrieve the values Packer needs:

```bash
terraform -chdir=terraform/packer-infra output -raw packer_subnet_id
terraform -chdir=terraform/packer-infra output -raw packer_iam_profile_name
```

### 2. Validate and build the image

Run from the `packer` directory. The output commands below read the subnet and profile from the Packer Terraform state:

```bash
cd packer
packer init .
packer fmt -check .
packer validate \
  -var "build_subnet_id=$(terraform -chdir=../terraform/packer-infra output -raw packer_subnet_id)" \
  -var "iam_instance_profile_name=$(terraform -chdir=../terraform/packer-infra output -raw packer_iam_profile_name)" \
  .
packer build \
  -var "build_subnet_id=$(terraform -chdir=../terraform/packer-infra output -raw packer_subnet_id)" \
  -var "iam_instance_profile_name=$(terraform -chdir=../terraform/packer-infra output -raw packer_iam_profile_name)" \
  .
```

Packer selects the latest matching Amazon Linux 2023 x86_64 base AMI, launches a temporary `t3.micro` builder, and uses the Ansible role at `packer/ansible/roles/webapp` to configure it. After provisioning succeeds, Packer creates an AMI and terminates the temporary builder. Record the resulting `ami-...` ID from the build output.

The build needs local AWS credentials, the Session Manager plugin, Packer's Amazon and Ansible plugins, and Ansible installed on the machine running Packer. The builder profile is temporary build access; it is separate from the SSM profile attached to application instances.

### 3. Clean up the temporary builder infrastructure

After Packer has created the AMI, the subnet and builder IAM role/profile are no longer needed. Remove only the Packer prerequisite resources:

```bash
terraform -chdir=terraform/packer-infra destroy
```

The AMI remains available after those resources are destroyed. Its EBS snapshots also remain and can incur storage charges until you deregister the AMI and remove its snapshots.

## Deploy the application infrastructure

After building a Packer AMI, run Terraform from the repository root. The compute module automatically looks up the latest available matching AMI during the plan:

```bash
terraform -chdir=terraform init
terraform -chdir=terraform fmt -check -recursive
terraform -chdir=terraform validate
terraform -chdir=terraform plan -out=tfplan
terraform -chdir=terraform show tfplan
```

Review the plan for expected resources and changes. Apply the saved plan only after reviewing it:

```bash
terraform -chdir=terraform apply tfplan
```

The GitHub plan and apply jobs use the same lookup. Their AWS IAM roles need `ec2:DescribeImages` permission so Terraform can query the account's AMIs. No `APP_AMI_ID` repository variable is required.

Building a new matching AMI does not immediately change running instances. The next Terraform plan detects the changed AMI ID and proposes a new launch template version. Applying that change uses the ASG's rolling instance refresh to replace instances gradually, using ALB health checks as the readiness signal. Review the plan before applying: selecting the latest image can replace the ASG instances.

## Test the deployment

Get the ALB DNS name from Terraform:

```bash
terraform -chdir=terraform output -raw alb_dns_name
```

Open `http://<alb-dns-name>` in a browser, substituting the output value, or test the health endpoint:

```bash
curl --fail http://<alb-dns-name>/health
```

Refresh the home page or repeat the request to observe responses from different instances. The ALB chooses a healthy target for each request, so a single refresh is not guaranteed to switch instances. The page's instance ID and Availability Zone show which target responded. Allow a few minutes after apply for the ASG instances and ALB health checks to become ready.

## Manage EC2 instances with Systems Manager

The application EC2 instances use Session Manager, so you can open a shell without allowing inbound SSH. The relevant pieces are:

1. The EC2 IAM role trusts the EC2 service (`ec2.amazonaws.com`).
2. The role has `AmazonSSMManagedInstanceCore`, and the launch template attaches its instance profile.
3. The SSM Agent runs on the instance and reaches Systems Manager over outbound HTTPS (port `443`). In this lab, the public subnet route and EC2 security group's HTTPS egress provide connectivity.

The role on an application instance lets the SSM Agent register and communicate with Systems Manager. Your local AWS identity separately needs permission to describe managed nodes and start sessions. The local AWS CLI also needs the Session Manager plugin installed.

Check managed nodes:

```bash
aws ssm describe-instance-information \
  --region us-east-1 \
  --query 'InstanceInformationList[].{InstanceId:InstanceId,Status:PingStatus,Platform:PlatformName,Agent:AgentVersion}' \
  --output table
```

Start a session to one of the project's running instance IDs:

```bash
aws ssm start-session --target i-0123456789abcdef0 --region us-east-1
```

Inside the session, check the generic `webapp` service and local health endpoint:

```bash
sudo systemctl is-active webapp
curl --fail http://localhost:8080/health
```

## Destroy test infrastructure

When you finish testing, destroy the application root resources:

```bash
terraform -chdir=terraform destroy
```

Review the destruction plan before confirming. This does not remove the separate S3 backend bucket, its state, or AMIs and snapshots created by Packer. The Packer prerequisite resources are managed separately with `terraform -chdir=terraform/packer-infra destroy`.

## Pull request CI and AWS authentication

The workflow in `.github/workflows/ci-validation.yaml` runs on pull requests targeting `main`:

1. Checks out the source without persisting the GitHub checkout token.
2. Sets up Terraform `1.17.2`, initializes without the backend, and runs `terraform fmt -check -recursive` and `terraform validate`.
3. Runs TFLint `0.66.0` recursively.
4. Runs Checkov against Terraform. It is currently advisory because `continue-on-error: true` keeps findings from failing the workflow.
5. Sets up Python `3.14`, installs the pinned `ansible-lint==26.11.0`, and lints `packer/ansible`.
6. For same-repository pull requests, assumes the `GitHubActions-TerraformPlan` IAM role using GitHub OIDC, initializes the S3 backend, creates a Terraform plan, and posts or updates the plan comment. The plan job is skipped for fork pull requests.

The plan job discovers the latest matching AMI through the compute module's `aws_ami` data source. The plan role needs `ec2:DescribeImages`, along with permissions to inspect Terraform-managed resources and access state, but it should not have permission to apply infrastructure.

OIDC avoids storing long-lived AWS keys in GitHub. The job requests a GitHub identity token; AWS STS validates it against the trust policy on the IAM role and returns temporary credentials. The IAM role's permissions determine which AWS actions the workflow can perform. The OIDC provider, role trust policies, and role permissions are configured in AWS outside this repository. Plan and apply use separate roles.

## Manual CD workflow

The `.github/workflows/terraform-apply.yaml` workflow uses GitHub's `workflow_dispatch` trigger. It does not apply automatically on push or merge. To deploy, open **Actions**, choose **Terraform Apply - Manual**, select the `main` branch, check the `confirm_apply` input, and select **Run workflow**.

The apply job runs only on `main` when `confirm_apply` is true. It assumes `GitHubActions-TerraformApply` using OIDC, initializes the S3 backend, prints a plan, applies Terraform with `-auto-approve`, and prints the ALB URL. `-auto-approve` lets Terraform run without an interactive terminal; starting the workflow and checking the confirmation input are the manual controls in this version. The apply role also needs `ec2:DescribeImages` for the AMI lookup.

There is no separate GitHub Environment reviewer approval step. The printed plan and subsequent apply are separate Terraform operations, so the printed plan is informative and is not guaranteed to be the exact plan applied. The workflow must be on the repository's default branch for its manual **Run workflow** control to be available there.

New pull requests use `.github/pull_request_template.md`, which asks for a summary, reason, verification steps, and review of CI, Terraform impact, and Checkov findings.

## Run checks locally

Run all configured pre-commit hooks from the repository root:

```bash
pre-commit run --all-files
```

The hooks include whitespace and YAML checks, yamllint, Terraform formatting/TFLint checks, and Ansible lint on `packer/ansible`. The PR workflow separately runs Terraform validation, Checkov, and Ansible lint.

Packer's HCL formatting and validation can be checked from `packer/` using the subnet and profile values from the Packer Terraform state. For commands, see [Build the AMI with Packer and Ansible](#build-the-ami-with-packer-and-ansible). The current GitHub Actions workflow does not run a Packer build; image creation is a manual process.

## Security design and current limitations

Implemented controls include:

- Separate ALB and EC2 security groups. EC2 accepts application traffic only from the ALB security group.
- No SSH ingress rule. SSM provides instance access without an open SSH port.
- IMDSv2 is required by the launch template.
- Ansible runs the app as a dedicated non-root `webapp` account and group.
- GitHub Actions uses OIDC and temporary AWS credentials rather than stored access keys.
- Separate plan, apply, Packer builder, and application-instance roles/profiles.
- Checkov and Ansible lint are part of PR validation; Checkov is currently non-blocking.

Current limitations to consider for a production design:

- The ALB uses plain HTTP on port `80`; HTTPS, an ACM certificate, and a domain name are not configured.
- The ALB and application EC2 instances use public subnets. Instances receive public IPs to allow outbound internet access without a NAT Gateway. Inbound app traffic is security-group restricted to the ALB, but private subnets and controlled egress would reduce direct internet exposure.
- EC2 egress allows HTTP/HTTPS to `0.0.0.0/0` for package downloads.
- The Packer image build is manual. Terraform selects the newest matching image at plan/apply time, so a new AMI is not deployed until Terraform is applied.
- There is no application database, WAF, application secret-management component, or GitHub Environment reviewer approval gate.

## Cost notes

This lab is not free while running. Potential charges include EC2 instance runtime, EBS root volumes, the ALB, public IPv4 addresses, and internet data transfer. The ASG has desired capacity `2` and can launch up to three instances. The Packer AMI and its EBS snapshots can also incur storage charges after the builder is terminated. Costs vary by region, runtime, traffic, and account eligibility for credits or free tier.

Use the two Terraform destroy commands when finished, and check the AWS Billing console for remaining resources. Keep the application S3 backend and state if you plan to reuse the project. Deregister unused AMIs and delete their snapshots when they are no longer needed.

## Next steps

- Automate Packer validation/building, image testing, and AMI promotion through a separate GitHub Actions workflow.
- Add HTTPS with ACM and a DNS name.
- Consider moving EC2 instances to private subnets with an intentional egress design.
- Add a GitHub Environment approval gate and apply a reviewed saved-plan artifact if the deployment needs a separate approval step.
- Decide which Checkov findings should become blocking CI checks.
