terraform {
required_version = ">=1.5"
}

provider aws {
region = "us-east-1"
}

resource "aws_instance" "test" {
ami = "ami-0a0081a88111d4715"
instance_type = "t2.micro"
}

resource "aws_ebs_volume" "test_volume" {
availability_zone = "us-east-1a"
size              = 8
}
