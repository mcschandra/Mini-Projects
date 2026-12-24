// Pin Terraform and the AWS provider used by this configuration.
terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

// Inputs for the deployment. Set secrets outside source control.
variable "aws_region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "us-east-1"
}

variable "name" {
  description = "Short name used to identify and tag the resources."
  type        = string
  default     = "web-app"
}

variable "ssh_ingress_cidr_blocks" {
  description = "CIDR blocks allowed to SSH to the private instances. Use trusted admin/VPN CIDRs."
  type        = list(string)

  validation {
    condition     = length(var.ssh_ingress_cidr_blocks) > 0
    error_message = "Provide at least one trusted CIDR for SSH access."
  }
}

variable "acm_certificate_arn" {
  description = "ARN of an ACM certificate in this region, covering the ALB's DNS name."
  type        = string
}

variable "db_name" {
  description = "Name of the PostgreSQL database."
  type        = string
  default     = "appdb"
}

variable "db_username" {
  description = "Self-managed PostgreSQL master username."
  type        = string
  default     = "appadmin"
}

variable "db_password" {
  description = "Self-managed PostgreSQL master password. Terraform state will contain this value."
  type        = string
  sensitive   = true
}

variable "s3_bucket_prefix" {
  description = "Globally unique prefix for the S3 static website bucket."
  type        = string
  default     = "web-app-static-site-"
}

variable "static_index_html" {
  description = "HTML content uploaded as the S3 website's index page."
  type        = string
  default     = "<!doctype html><html><head><meta charset=\"utf-8\"><title>Web app</title></head><body><h1>Static site is live</h1></body></html>"
}

// Use two available AZs and the latest Canonical Ubuntu 24.04 x86_64 image.
data "aws_availability_zones" "available" {
  state = "available"
}

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

locals {
  availability_zones = slice(data.aws_availability_zones.available.names, 0, 2)
  common_tags = {
    Project   = var.name
    ManagedBy = "Terraform"
  }
}

// Network: public ALB/NAT subnets and separate private app/database subnets.
resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(local.common_tags, { Name = "${var.name}-vpc" })
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = merge(local.common_tags, { Name = "${var.name}-igw" })
}

resource "aws_subnet" "public" {
  count = 2

  vpc_id                  = aws_vpc.main.id
  availability_zone       = local.availability_zones[count.index]
  cidr_block              = "10.0.${count.index}.0/24"
  map_public_ip_on_launch = true

  tags = merge(local.common_tags, { Name = "${var.name}-public-${count.index + 1}" })
}

resource "aws_subnet" "private_app" {
  count = 2

  vpc_id                  = aws_vpc.main.id
  availability_zone       = local.availability_zones[count.index]
  cidr_block              = "10.0.${count.index + 10}.0/24"
  map_public_ip_on_launch = false

  tags = merge(local.common_tags, { Name = "${var.name}-private-app-${count.index + 1}" })
}

resource "aws_subnet" "private_db" {
  count = 2

  vpc_id                  = aws_vpc.main.id
  availability_zone       = local.availability_zones[count.index]
  cidr_block              = "10.0.${count.index + 20}.0/24"
  map_public_ip_on_launch = false

  tags = merge(local.common_tags, { Name = "${var.name}-private-db-${count.index + 1}" })
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = merge(local.common_tags, { Name = "${var.name}-public-rt" })
}

resource "aws_route_table_association" "public" {
  count = 2

  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

resource "aws_eip" "nat" {
  count  = 2
  domain = "vpc"

  tags = merge(local.common_tags, { Name = "${var.name}-nat-eip-${count.index + 1}" })
}

resource "aws_nat_gateway" "main" {
  count = 2

  allocation_id = aws_eip.nat[count.index].id
  subnet_id     = aws_subnet.public[count.index].id

  depends_on = [aws_internet_gateway.main]
  tags       = merge(local.common_tags, { Name = "${var.name}-nat-${count.index + 1}" })
}

// Each private AZ routes outbound package downloads through its local NAT gateway.
resource "aws_route_table" "private_app" {
  count = 2

  vpc_id = aws_vpc.main.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.main[count.index].id
  }

  tags = merge(local.common_tags, { Name = "${var.name}-private-app-rt-${count.index + 1}" })
}

resource "aws_route_table_association" "private_app" {
  count = 2

  subnet_id      = aws_subnet.private_app[count.index].id
  route_table_id = aws_route_table.private_app[count.index].id
}

resource "aws_route_table_association" "private_db" {
  count = 2

  subnet_id      = aws_subnet.private_db[count.index].id
  route_table_id = aws_route_table.private_app[count.index].id
}

// ALB accepts public web traffic; app and database access is restricted by source SG.
resource "aws_security_group" "alb" {
  name        = "${var.name}-alb-sg"
  description = "Allow public HTTP and HTTPS to the application load balancer."
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "HTTP"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "HTTPS"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(local.common_tags, { Name = "${var.name}-alb-sg" })
}

resource "aws_security_group" "app" {
  name        = "${var.name}-app-sg"
  description = "Allow web traffic only from the ALB and SSH from trusted CIDRs."
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "HTTP from ALB"
    from_port       = 80
    to_port         = 80
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  ingress {
    description     = "HTTPS from ALB"
    from_port       = 443
    to_port         = 443
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(local.common_tags, { Name = "${var.name}-app-sg" })
}

resource "aws_vpc_security_group_ingress_rule" "ssh" {
  for_each = toset(var.ssh_ingress_cidr_blocks)

  security_group_id = aws_security_group.app.id
  description       = "SSH from trusted admin CIDR ${each.value}"
  cidr_ipv4         = each.value
  from_port         = 22
  to_port           = 22
  ip_protocol       = "tcp"
}

resource "aws_security_group" "db" {
  name        = "${var.name}-db-sg"
  description = "Allow PostgreSQL only from the application instances."
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "PostgreSQL from application instances"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.app.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(local.common_tags, { Name = "${var.name}-db-sg" })
}

resource "aws_lb" "main" {
  name               = "${var.name}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = aws_subnet.public[*].id

  tags = merge(local.common_tags, { Name = "${var.name}-alb" })
}

// Each target group contains one instance; app2 paths are routed to the second target.
resource "aws_lb_target_group" "app" {
  count = 2

  name        = "${var.name}-app-${count.index + 1}"
  port        = 80
  protocol    = "HTTP"
  target_type = "instance"
  vpc_id      = aws_vpc.main.id

  health_check {
    enabled             = true
    path                = "/"
    protocol            = "HTTP"
    matcher             = "200"
    interval            = 30
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = merge(local.common_tags, { Name = "${var.name}-app-${count.index + 1}" })
}

resource "aws_instance" "app" {
  count = 2

  ami                         = data.aws_ami.ubuntu.id
  instance_type               = "t3.micro"
  subnet_id                   = aws_subnet.private_app[count.index].id
  vpc_security_group_ids      = [aws_security_group.app.id]
  associate_public_ip_address = false
  user_data                   = <<-EOF
    #!/bin/bash
    set -e
    apt-get update -y
    DEBIAN_FRONTEND=noninteractive apt-get install -y nginx
    printf '<!doctype html><html><body><h1>${var.name} - app ${count.index + 1}</h1></body></html>' > /var/www/html/index.html
    systemctl enable --now nginx
  EOF

  root_block_device {
    encrypted   = true
    volume_type = "gp3"
    volume_size = 8
  }

  tags = merge(local.common_tags, { Name = "${var.name}-app-${count.index + 1}" })
}

resource "aws_lb_target_group_attachment" "app" {
  count = 2

  target_group_arn = aws_lb_target_group.app[count.index].arn
  target_id        = aws_instance.app[count.index].id
  port             = 80
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.main.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"

    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

// TLS terminates at the ALB; it forwards HTTP to the private instances.
resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.main.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = var.acm_certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app[0].arn
  }
}

resource "aws_lb_listener_rule" "app2" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 10

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app[1].arn
  }

  condition {
    path_pattern {
      values = ["/app2", "/app2/*"]
    }
  }
}

// Private, encrypted PostgreSQL with Multi-AZ availability and managed backups.
resource "aws_db_subnet_group" "main" {
  name       = "${var.name}-db-subnets"
  subnet_ids = aws_subnet.private_db[*].id

  tags = merge(local.common_tags, { Name = "${var.name}-db-subnets" })
}

resource "aws_db_instance" "postgres" {
  identifier                  = "${var.name}-postgres"
  engine                      = "postgres"
  instance_class              = "db.t3.micro"
  allocated_storage           = 20
  storage_type                = "gp3"
  storage_encrypted           = true
  db_name                     = var.db_name
  username                    = var.db_username
  password                    = var.db_password
  manage_master_user_password = false
  db_subnet_group_name        = aws_db_subnet_group.main.name
  vpc_security_group_ids      = [aws_security_group.db.id]
  publicly_accessible         = false
  multi_az                    = true
  backup_retention_period     = 7
  deletion_protection         = true
  skip_final_snapshot         = true

  tags = merge(local.common_tags, { Name = "${var.name}-postgres" })
}

// Public-read S3 website bucket; the website endpoint itself supports HTTP only.
resource "aws_s3_bucket" "static_site" {
  bucket_prefix = var.s3_bucket_prefix

  tags = merge(local.common_tags, { Name = "${var.name}-static-site" })
}

resource "aws_s3_bucket_website_configuration" "static_site" {
  bucket = aws_s3_bucket.static_site.id

  index_document {
    suffix = "index.html"
  }

  error_document {
    key = "index.html"
  }
}

resource "aws_s3_bucket_public_access_block" "static_site" {
  bucket = aws_s3_bucket.static_site.id

  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = false
  restrict_public_buckets = false
}

resource "aws_s3_bucket_policy" "static_site" {
  bucket = aws_s3_bucket.static_site.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "PublicReadWebsiteObjects"
      Effect    = "Allow"
      Principal = "*"
      Action    = ["s3:GetObject"]
      Resource  = "${aws_s3_bucket.static_site.arn}/*"
    }]
  })

  depends_on = [aws_s3_bucket_public_access_block.static_site]
}

resource "aws_s3_object" "index" {
  bucket       = aws_s3_bucket.static_site.id
  key          = "index.html"
  content      = var.static_index_html
  content_type = "text/html; charset=utf-8"
}

// Useful endpoints and addresses after apply.
output "alb_dns_name" {
  description = "Use this DNS name with the domain on the ACM certificate."
  value       = aws_lb.main.dns_name
}

output "static_website_endpoint" {
  description = "S3 static website endpoint (HTTP only)."
  value       = aws_s3_bucket_website_configuration.static_site.website_endpoint
}

output "postgres_endpoint" {
  description = "Private PostgreSQL endpoint reachable from the application security group."
  value       = aws_db_instance.postgres.address
}
