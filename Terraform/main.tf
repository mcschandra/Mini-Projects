terraform {
required-version = ">=1.5"
}

provider aws {
region = "us-east-1"
}

resource "aws_instance" "test" {
ami = ec2.ami.ami_id
instance_type = ec2.type.instace_type
}

