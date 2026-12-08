# Lab 8: AWS Application Load Balancer and Auto Scaling Group

This repository provisions a small AWS environment for a Python web application. Terraform creates the network, security groups, an Application Load Balancer (ALB), an EC2 Auto Scaling Group (ASG), and the IAM resources the EC2 instances use to register with AWS Systems Manager (SSM).

The application is installed on each EC2 instance during launch using EC2 user data. GitHub Actions validates Terraform on pull requests and, for pull requests from this repository, creates a Terraform plan and posts it as a pull request comment using GitHub OIDC authentication to AWS. A separate workflow can be started manually to apply Terraform changes from `main`.

> This is a learning and assessment project. The current deployment uses HTTP and public subnets for both the ALB and EC2 instances. See [Security design and current limitations](#security-design-and-current-limitations) before adapting it for production.

## Contents

- [Architecture](#architecture)
- [Repository layout](#repository-layout)
- [AWS resources](#aws-resources)
- [Application behavior](#application-behavior)
- [Prerequisites](#prerequisites)
- [Deploy manually](#deploy-manually)
- [Test the deployment](#test-the-deployment)
- [Destroy the test infrastructure](#destroy-the-test-infrastructure)
- [Pull request CI and AWS authentication](#pull-request-ci-and-aws-authentication)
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

    GH[GitHub Actions] -->|OIDC for pull request plan| PLANROLE[Terraform plan IAM role]
    GH -->|OIDC for manual apply from main| APPLYROLE[Terraform apply IAM role]
    PLANROLE -->|temporary credentials| AWS[AWS APIs and Terraform state]
    APPLYROLE -->|temporary credentials| AWS
```

Terraform uses modules so the root configuration composes the networking, security group, IAM, ALB, and compute resources. The EC2 instances are placed in two public subnets and receive public IP addresses. The ALB distributes HTTP requests to healthy EC2 targets on port `8080`.

The ASG's desired capacity is `2`, with a minimum of `1` and maximum of `3`. It can launch instances in either subnet/AZ. The demo page displays each responding instance's ID, private IP, and Availability Zone, making it easy to observe requests reaching different instances.

## Repository layout

```text
.
├── .github/
│   ├── pull_request_template.md # Prompts and review checklist for new pull requests
│   └── workflows/
│       ├── ci-validation.yaml   # Pull request validation and Terraform plan comment
│       └── terraform-apply.yaml # Manually triggered Terraform apply from main
├── app/
│   ├── app.py                  # FastAPI demo application
│   └── requirements.txt        # Python dependencies
└── terraform/
    ├── main.tf                 # Composes the Terraform modules
    ├── provider.tf             # Terraform/provider versions and S3 backend
    ├── outputs.tf              # Root outputs, including the ALB DNS name
    └── modules/
        ├── alb/                # ALB, listener, target group, health check
        ├── compute/            # Launch template, AMI lookup, ASG, user data
        ├── iam/                # EC2 SSM role and instance profile
        ├── networking/         # VPC, public subnets, internet gateway, routes
        └── security_group/     # ALB and EC2 traffic rules
```

## AWS resources

Terraform provisions the following application infrastructure in `us-east-1`:

| Component | Purpose |
| --- | --- |
| VPC (`10.0.0.0/16`) | Isolated network for the application resources. |
| Two public subnets (`10.0.1.0/24`, `10.0.2.0/24`) | Place the ALB and ASG instances in separate Availability Zones where the selected instance type is offered. |
| Internet gateway and public route table | Provide internet routing for the public subnets, including outbound access used during instance setup. |
| ALB security group | Accepts inbound HTTP on port `80`; sends application traffic to the EC2 security group on port `8080`. |
| EC2 security group | Accepts port `8080` only from the ALB security group. Allows outbound HTTP/HTTPS for package installation and instance connectivity. No inbound SSH rule is configured. |
| Application Load Balancer | Public entry point; listens on HTTP port `80` and forwards requests to healthy targets. |
| Target group | Registers ASG instances on HTTP port `8080`; checks `GET /health`. |
| Launch template | Uses the latest matching Amazon Linux 2023 x86_64 AMI, `t3.micro` by default, requires IMDSv2, attaches the SSM instance profile, and runs the application setup script. |
| Auto Scaling Group | Maintains the configured EC2 capacity across the two public subnets and attaches instances to the ALB target group. |
| EC2 IAM role and instance profile | Allows EC2 to assume the role and use `AmazonSSMManagedInstanceCore` for Systems Manager management. |

The root Terraform configuration exports `alb_dns_name`. The S3 backend is configured separately from the application resources and must already exist before Terraform can initialize it. State locking uses the S3 lock file (`use_lockfile = true`).

## Application behavior

The app is a FastAPI service served by Uvicorn:

- `GET /` returns the demo page with the instance ID, private IP, Availability Zone, and application port.
- `GET /health` returns a small health response and is used by the ALB target group's health check.

At instance launch, EC2 user data updates Amazon Linux packages, installs Python, creates a system account named `kronia`, copies the app and requirements into `/opt/app`, creates a Python virtual environment, installs the pinned Python packages, and starts the `kronia` systemd service. The service listens on `0.0.0.0:8080`.


## Prerequisites

- An AWS account and credentials configured locally through an AWS CLI profile or another supported AWS credential provider. Do not put access keys in Terraform files.
- Permissions to create the Terraform resources in `us-east-1` and access the Terraform state bucket.
- Terraform CLI `1.17.2` (the version used by GitHub Actions).
- The pre-existing S3 bucket configured in `terraform/provider.tf`. Update the backend bucket/key/region to match your own backend before initializing if needed.
- Internet access from the EC2 instances during boot so they can install OS packages and Python requirements.

The GitHub Actions AWS role and OIDC provider are AWS account setup items; they are not created by this Terraform configuration. See [Pull request CI and AWS authentication](#pull-request-ci-and-aws-authentication).

## Deploy manually

Run these commands from the repository root. Terraform uses the configured remote S3 backend and your currently selected local AWS credentials/profile.

```bash
terraform -chdir=terraform init
terraform -chdir=terraform fmt -check -recursive
terraform -chdir=terraform validate
terraform -chdir=terraform plan -out=tfplan
terraform -chdir=terraform show tfplan
```

Review the plan carefully. It should show the expected application resources and should not show unrelated changes in your AWS account. If it is correct, apply the saved plan:

```bash
terraform -chdir=terraform apply tfplan
```

Terraform prompts for confirmation when applying the saved plan. The first deployment takes several minutes because EC2 instances must boot, install packages, start the app, and pass ALB health checks.

If the infrastructure is already deployed, inspect `terraform plan` first; it may show no changes. Do not apply a plan that contains unexpected replacements or deletions.

## Test the deployment

Get the ALB DNS name from Terraform:

```bash
terraform -chdir=terraform output -raw alb_dns_name
```

Open `http://<alb-dns-name>` in a browser, substituting the output value. For example:

```text
http://lab8-alb-xxxxxxxx.us-east-1.elb.amazonaws.com
```

The ALB DNS name is an output generated for the deployment; it can change if the ALB is recreated. Allow a few minutes after applying for the instances and health checks to become ready.

Check the health endpoint with `curl`:

```bash
curl --fail http://<alb-dns-name>/health
```

Refresh the home page or repeat the request to observe responses from different instances. Because the ALB chooses a healthy target for each request, a particular refresh is not guaranteed to switch instances. The page's instance ID and Availability Zone make the responding target visible.

## Destroy the test infrastructure

The ALB and EC2 instances can continue to incur charges while running. When you have finished testing, remove the application infrastructure:

```bash
terraform -chdir=terraform destroy
```

Review Terraform's destroy plan and confirm the prompt. This destroys resources managed by this Terraform state. The separately provisioned S3 backend bucket and its state are not part of this application configuration and remain in place.

## Pull request CI and AWS authentication

The workflow in `.github/workflows/ci-validation.yaml` runs for pull requests targeting `main`:

1. Checks out the repository without persisting the checkout token.
2. Sets up Terraform `1.17.2` and initializes without a backend for static validation.
3. Runs `terraform fmt -check -recursive` and `terraform validate`.
4. Runs TFLint `0.66.0` recursively.
5. Runs Checkov against the Terraform configuration. Checkov is currently configured with `continue-on-error: true`, so its findings are visible but do not fail the workflow.
6. For a pull request from a branch in this same repository, assumes the `GitHubActions-TerraformPlan` IAM role using GitHub OIDC, initializes the S3 backend, generates a plan, and posts or updates the plan comment on the pull request. The plan job is skipped for fork pull requests.

OIDC avoids storing long-lived AWS access keys as GitHub secrets. The workflow can request an identity token because its plan job has `id-token: write`; AWS STS validates that token against the role's trust policy and returns temporary credentials. The IAM role's permissions determine what Terraform can do. The plan role is intended for planning and state locking, not for applying infrastructure.

The AWS OIDC identity provider, role trust policies, and role permissions are configured in AWS outside this repository. The plan and apply workflows use separate IAM roles: the plan role is intended for planning and state locking, while the apply role can update the Terraform-managed resources and state. Each role should trust only the intended repository/ref. The plan workflow skips fork pull requests.

## Manual CD workflow

The `.github/workflows/terraform-apply.yaml` workflow uses GitHub's `workflow_dispatch` trigger. It does not apply automatically when code is pushed or merged. To deploy, a repository user with permission to run workflows opens **Actions**, selects **Terraform Apply - Manual**, chooses the `main` branch, checks the `confirm_apply` input, and selects **Run workflow**.

The apply job runs only when the selected ref is `main` and `confirm_apply` is `true`. It checks out the repository, sets up Terraform `1.17.2`, uses GitHub OIDC to assume `GitHubActions-TerraformApply`, initializes the S3 backend, runs `terraform plan`, runs `terraform apply -auto-approve`, and prints the ALB URL. `-auto-approve` allows Terraform to run unattended on the GitHub runner; starting the workflow and checking the confirmation input are the manual controls in this version.

There is no separate GitHub Environment reviewer approval step. The plan is printed in the workflow log, then `terraform apply` runs as a separate command and creates its own plan before applying. Therefore, the printed plan is informative; it is not a saved plan artifact that is guaranteed to be the exact plan applied. The workflow file must be merged to the repository's default branch before its manual **Run workflow** control is available there.

New pull requests also use the template in `.github/pull_request_template.md`. It asks the author to summarize what changed and why, describe verification, and review the CI results, Terraform plan impact, and any Checkov findings. GitHub fills this template into the pull request description when a contributor opens a PR.

## Run checks locally

If pre-commit is installed, run all configured hooks from the repository root:

```bash
pre-commit run --all-files
```

The hooks check trailing whitespace, end-of-file newlines, YAML syntax and style, large added files, Terraform formatting, and Terraform/TFLint issues. The CI workflow separately runs Terraform validation and Checkov.

The individual Terraform checks can also be run from the repository root:

```bash
terraform -chdir=terraform fmt -check -recursive
terraform -chdir=terraform init -backend=false -input=false
terraform -chdir=terraform validate
tflint --recursive --chdir=terraform
```

For a real plan against the remote backend, use `terraform -chdir=terraform init` without `-backend=false`, and make sure the active AWS identity is authorized to read the state and describe the resources in the plan.

## Security design and current limitations

Implemented security measures include:

- Separate ALB and EC2 security groups. The app port is reachable by the EC2 instances only from the ALB security group.
- No SSH ingress rule. The EC2 role and instance profile support Systems Manager access instead of requiring inbound SSH.
- IMDSv2 is required by the launch template.
- The app runs under a dedicated non-root `kronia` system account.
- GitHub Actions authenticates to AWS with OIDC and temporary role credentials rather than stored AWS access keys.
- The PR plan role is separate from the EC2 SSM role and from any future apply role.

Current limitations to consider for a production design:

- The ALB accepts plain HTTP on port `80`; HTTPS, a certificate, and a domain name are not configured.
- Both the ALB and EC2 instances use public subnets. EC2 instances have public IPs to allow outbound internet access without a NAT Gateway. Their security group restricts inbound app traffic to the ALB, but moving instances to private subnets and adding controlled egress would reduce their direct internet exposure.
- The security group allows outbound HTTP/HTTPS to `0.0.0.0/0` to support package installation. Egress could be more tightly controlled in a hardened design.
- Checkov is non-blocking in CI. Review its findings and decide which controls should become required checks.
- There is no separate GitHub Environment reviewer approval step, Ansible configuration, WAF, database, or application secret-management component in the current version.
- The AMI lookup selects the most recent matching Amazon Linux 2023 image. Re-running a plan later may select a newer AMI.

## Cost notes

This is a cost-conscious lab but it is not free while running. Potential charges include EC2 instance runtime, EBS root volumes, the ALB and its processed traffic, public IPv4 addresses, and internet data transfer. The ASG is configured for two desired instances and may launch up to three. Charges depend on region, runtime, traffic, and account eligibility for any AWS credits or free tier.

Use `terraform destroy` after the test and check the AWS Billing console for remaining resources or charges. The S3 backend bucket is intentionally retained for Terraform state and may have small storage/request charges.

## Next steps

Possible extensions for the assessment include:

- Add an HTTPS listener with an ACM certificate and a DNS name.
- Consider adding a GitHub Environment approval gate if deployments later need a second reviewer, and make the apply workflow apply a saved plan artifact if the exact reviewed plan must be applied.
- Add Ansible playbooks or another configuration-management step if the exercise requires separating infrastructure provisioning from application configuration.
