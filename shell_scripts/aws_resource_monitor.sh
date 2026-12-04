#!/bin/bash

# AWS active-resource listing utility.
#
# This script lists commonly used AWS resources that are currently active or
# available in the account:
#   - EC2 instances in the running state
#   - All EBS volumes
#   - All EBS snapshots owned by the account
#   - RDS database instances that are available
#   - Elastic IP addresses allocated to the account
#   - S3 buckets (S3 is global, so they are listed once)
#   - EFS file systems that are available
#
# Regional resources use the AWS region configured in the AWS CLI,
# AWS_DEFAULT_REGION, or AWS_REGION. S3 buckets are returned globally because
# S3 has no regional describe-instances-style API.
#
# Prerequisites:
#   - AWS CLI v2, installed and available on PATH.
#   - AWS credentials or an IAM role with read-only access to the resources
#     listed below.
#   - A configured AWS region (or AWS_DEFAULT_REGION/AWS_REGION).
#
# Required read permissions include:
#   - ec2:DescribeInstances
#   - ec2:DescribeVolumes
#   - ec2:DescribeSnapshots
#   - ec2:DescribeAddresses
#   - rds:DescribeDBInstances
#   - s3:ListAllMyBuckets
#   - elasticfilesystem:DescribeFileSystems
#
# Notes:
#   - "Active" is resource-specific: EC2 running, EBS existing, RDS available,
#     EIP allocated, S3 existing, and EFS available.
#   - Stopped EC2, stopped/deleted RDS, deleting EFS, and
#     other inactive resources are omitted.
#   - An Elastic IP may be allocated but not associated with an instance.
#   - The script does not terminate or modify any AWS resources.

set -euo pipefail

# Stop with a clear setup error instead of allowing an AWS CLI command to fail
# with a generic command-not-found message.
if ! command -v aws &>/dev/null; then
    echo "Error: AWS CLI is not installed or is not available on PATH." >&2
    exit 1
fi

# Resolve the region used for EC2, EBS, RDS, EIP, and EFS calls. AWS CLI
# configuration is normally more descriptive than shell environment variables,
# but environment variables are accepted when no profile region is configured.
CONFIGURED_REGION=$(aws configure get region 2>/dev/null || true)
REGION="${AWS_DEFAULT_REGION:-${AWS_REGION:-$CONFIGURED_REGION}}"
if [ -z "$REGION" ]; then
    echo "Error: No AWS region is configured." >&2
    echo "Run 'aws configure', set AWS_REGION, or set AWS_DEFAULT_REGION." >&2
    exit 1
fi

# Verify credentials before printing several empty sections. This does not
# require permissions beyond STS GetCallerIdentity and prevents misleading output.
if ! aws sts get-caller-identity --output text >/dev/null 2>&1; then
    echo "Error: AWS credentials are missing or invalid." >&2
    exit 1
fi

echo "AWS Active Resources"
echo "Account: $(aws sts get-caller-identity --query 'Account' --output text)"
echo "Region: $REGION"
echo

# --- RUNNING EC2 INSTANCES ---
# DescribeInstances can return reservations containing several instances.
# The JMESPath filter keeps only instances whose state name is "running".
echo "=== Running EC2 Instances ==="
aws ec2 describe-instances \
    --filters "Name=instance-state-name,Values=running" \
    --region "$REGION" \
    --query 'Reservations[].Instances[].{
        Name: Tags[?Key==`Name`].Value | [0],
        ID: InstanceId,
        Type: InstanceType,
        IP: PublicIpAddress,
        AZ: Placement.AvailabilityZone,
        State: State.Name
    }' \
    --output table
echo

# --- ALL EBS VOLUMES ---
# This section lists every EBS volume in the selected region, regardless of
# whether it is attached, available, in-use, creating, or deleting.
echo "=== All EBS Volumes ==="
aws ec2 describe-volumes \
    --region "$REGION" \
    --query 'Volumes[].{
        ID: VolumeId,
        SizeGB: Size,
        Type: VolumeType,
        State: State,
        Encrypted: Encrypted,
        AZ: AvailabilityZone,
        Attachments: Attachments[].InstanceId
    }' \
    --output table
echo

# --- ALL EBS SNAPSHOTS ---
# Owner=Id with the account ID prevents public or third-party snapshots from
# being included; it lists only snapshots owned by this AWS account.
echo "=== EBS Snapshots Owned by Account ==="
ACCOUNT_ID=$(aws sts get-caller-identity --query 'Account' --output text)
aws ec2 describe-snapshots \
    --owner-ids "$ACCOUNT_ID" \
    --region "$REGION" \
    --query 'Snapshots[].{
        ID: SnapshotId,
        VolumeID: VolumeId,
        SizeGB: VolumeSize,
        State: State,
        Encrypted: Encrypted,
        Description: Description,
        Started: StartTime
    }' \
    --output table
echo

# --- AVAILABLE RDS INSTANCES ---
# Available RDS instances are running and accepting database connections.
# The Status field is included to make the filter and returned state explicit.
echo "=== Available RDS Instances ==="
aws rds describe-db-instances \
    --region "$REGION" \
    --query 'DBInstances[?DBInstanceStatus==`available`].{
        ID: DBInstanceIdentifier,
        Engine: Engine,
        Version: EngineVersion,
        Class: DBInstanceClass,
        SizeGB: AllocatedStorage,
        AZ: AvailabilityZone,
        Endpoint: Endpoint.Address,
        Status: DBInstanceStatus
    }' \
    --output table
echo

# --- ELASTIC IP ADDRESSES ---
# describe-addresses lists allocated Elastic IPs. AssociationId and InstanceId
# reveal whether an address is assigned to an instance or is currently unused.
echo "=== Elastic IP Addresses ==="
aws ec2 describe-addresses \
    --region "$REGION" \
    --query 'Addresses[].{
        PublicIP: PublicIp,
        AllocationID: AllocationId,
        AssociationID: AssociationId,
        InstanceID: InstanceId,
        NetworkInterfaceID: NetworkInterfaceId
    }' \
    --output table
echo

# --- S3 BUCKETS ---
# S3 bucket names are account-global, and ListBuckets does not require a region.
# The query omits the account owner and prints each bucket with its creation date.
echo "=== S3 Buckets ==="
aws s3api list-buckets \
    --query 'Buckets[].{
        Name: Name,
        Created: CreationDate
    }' \
    --output table
echo

# --- AVAILABLE EFS FILE SYSTEMS ---
# EFS file systems use lifecycle states. Available systems are ready for access;
# creating and deleting systems are excluded to represent active resources only.
echo "=== Available EFS File Systems ==="
aws efs describe-file-systems \
    --region "$REGION" \
    --query 'FileSystems[?LifeCycleState==`available`].{
        ID: FileSystemId,
        Name: Name,
        SizeBytes: SizeInBytes.Value,
        PerformanceMode: PerformanceMode,
        ThroughputMode: ThroughputMode,
        State: LifeCycleState
    }' \
    --output table

