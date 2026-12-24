# AWS Web Application Infrastructure

## Project scope

This Terraform configuration provisions a small, multi-AZ AWS environment for a web application:

- A VPC with two public subnets, two private application subnets, and two private database subnets, distributed across two available Availability Zones.
- One public Application Load Balancer (ALB), spanning the public subnets.
- Two Ubuntu 24.04 EC2 instances, one in each private application subnet. User data installs Nginx and serves a simple instance-specific page.
- Two ALB target groups, one per EC2 instance. HTTPS requests for `/app2` and `/app2/*` go to the second instance; other paths go to the first.
- An HTTP listener that redirects to HTTPS, and an HTTPS listener that terminates TLS using an existing ACM certificate. The ALB forwards HTTP to the instances.
- A private PostgreSQL RDS instance in the private database subnets, with encryption at rest, Multi-AZ enabled, and seven-day automated backups.
- An S3 static website bucket with a public-read policy and an uploaded `index.html`. The page content can be changed through `static_index_html`.
- Per-AZ NAT gateways so private instances can access package repositories without public IP addresses.

## Prerequisites

- Terraform 1.5 or later.
- AWS credentials configured for the CLI or environment, with permission to create the resources in this configuration.
- An ACM certificate already issued in the selected AWS region. Its domain should match the domain you use to access the ALB.
- A trusted SSH source CIDR and a routable path to the private subnets (for example, VPN or peering). This configuration adds an SSH security-group rule but does not create a bastion, VPN, SSH key pair, or SSM access.

## Configure inputs

Edit `terraform.tfvars` before planning:

- Replace the example `ssh_ingress_cidr_blocks` entry with your trusted admin/VPN CIDR. For one IPv4 address, use `/32`; do not use `0.0.0.0/0`.
- Replace `acm_certificate_arn` with a real ACM certificate ARN in `aws_region`.
- Set the PostgreSQL password when Terraform prompts. Alternatively, supply `TF_VAR_db_password` through a secure environment or secret manager; do not commit secrets.

The local `.gitignore` excludes `terraform.tfvars` and Terraform state files. Terraform state still contains the RDS password, so use a protected state backend for shared or production deployments.

Optional inputs include `name`, `db_name`, `db_username`, `s3_bucket_prefix`, and `static_index_html`; their defaults are defined in `main.tf`.

## Deploy

Run these commands from this directory:

```sh
terraform init
terraform validate
terraform plan
terraform apply
```

Do not apply while the example SSH CIDR or ACM certificate ARN remains in `terraform.tfvars`.

## Outputs

- `alb_dns_name`: ALB DNS name for DNS configuration and HTTPS access.
- `static_website_endpoint`: S3 website endpoint (HTTP only).
- `postgres_endpoint`: private RDS endpoint, reachable only from the application security group.

## Security, availability, and cost notes

- The ALB accepts HTTP/HTTPS from the internet. EC2 web ports accept traffic only from the ALB security group; SSH accepts the configured CIDRs. RDS is not publicly accessible and accepts PostgreSQL only from the application security group.
- The static S3 website is intentionally public-read and uses an HTTP-only website endpoint. For HTTPS on the static site, add a CloudFront distribution and an appropriate origin access design.
- NAT gateways in both AZs and Multi-AZ RDS improve availability but add ongoing cost. Review AWS pricing for the selected region and instance sizes before applying.
- RDS deletion protection is enabled. If you disable it and destroy the database, `skip_final_snapshot = true` means Terraform will not retain a final snapshot.
- Terraform-managed infrastructure may incur charges until destroyed. Review the plan before applying and clean up resources when they are no longer needed.
