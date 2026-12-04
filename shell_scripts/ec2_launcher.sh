#!/bin/bash

# Interactive AWS EC2 instance launcher.
# 
# This script gathers launch choices from the terminal, selects a recent AMI
# for the chosen operating system, optionally creates an SSH-key configuration,
# and passes the resolved values to `aws ec2 run-instances`.
#
# Prerequisites:
#   - Bash (the script uses arrays and the `select` menu).
#   - AWS CLI v2, installed and available on PATH.
#   - `jq`, used to parse the JSON response containing security groups.
#   - AWS credentials or an IAM role that permits ec2:DescribeImages,
#     ec2:DescribeKeyPairs, ec2:DescribeSecurityGroups, and ec2:RunInstances.
#   - A configured AWS region (or AWS_DEFAULT_REGION/AWS_REGION).
#   - Network and account quotas sufficient for the selected instance type.
#
# Security notes:
#   - The local-public-key option writes a temporary shell script containing
#     the public key. The script is deleted after the launch command finishes.
#   - Public keys are not secrets, but the AWS launch operation is irreversible
#     by this script: run-instances creates billable infrastructure immediately.
#   - The script does not create a security group or open inbound firewall ports.

# Before querying AWS, verify jq because it is needed later to extract the
# security group ID from the structured JSON returned by the AWS CLI.
if ! command -v jq &> /dev/null; then
    echo "Error: 'jq' is not installed. Please install it to run this script."
    exit 1
fi

echo "--- Advanced AWS Instance Launcher ---"

# --- 1. INSTANCE NAME ---
# The name is stored in an EC2 instance tag, not in the EC2 instance model itself.
# It is used later by the run-instances tag specification for easy identification.
read -p "Enter Instance Name: " INSTANCE_NAME

# --- 2. SELECT AMI CATEGORY & IMAGE ---
# Present a terminal menu for the OS family. The `select` loop stays active
# until one of the valid cases calls `break`; empty or invalid selections are
# therefore retried rather than proceeding with an unset AMI.
echo "Select OS Type:"
options=("Amazon Linux 2023" "Ubuntu 24.04 LTS" "Windows Server 2022" "Red Hat 9")
select OS in "${options[@]}"; do
    case $OS in
        "Amazon Linux 2023")
            # Amazon owns and publishes this AMI family. Filtering by name selects
            # the x86_64 kernel-6.1 variant, then sort_by chooses the newest
            # image by CreationDate.
            AMI_ID=$(aws ec2 describe-images --owners amazon --filters "Name=name,Values=al2023-ami-2023*-kernel-6.1-x86_64" --query 'sort_by(Images, &CreationDate)[-1].ImageId' --output text)
            break;;
        "Ubuntu 24.04 LTS")
            # Canonical's AWS account ID owns Ubuntu AMIs. The wildcard selects
            # the Noble (24.04) amd64 server images in the gp3 HVM layout.
            AMI_ID=$(aws ec2 describe-images --owners 099720109477 --filters "Name=name,Values=ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*" --query 'sort_by(Images, &CreationDate)[-1].ImageId' --output text)
            break;;
        "Windows Server 2022")
            # Amazon publishes Windows base AMIs; this filter selects the English
            # full Desktop Experience base image rather than another Windows edition.
            AMI_ID=$(aws ec2 describe-images --owners amazon --filters "Name=name,Values=Windows_Server-2022-English-Full-Base-*" --query 'sort_by(Images, &CreationDate)[-1].ImageId' --output text)
            break;;
        "Red Hat 9")
            # Red Hat's AWS account ID owns RHEL AMIs. The wildcard matches HVM
            # RHEL 9 images and sort_by selects the newest x86_64 result.
            AMI_ID=$(aws ec2 describe-images --owners 309956199498 --filters "Name=name,Values=RHEL-9.*_HVM-*-x86_64-*" --query 'sort_by(Images, &CreationDate)[-1].ImageId' --output text)
            break;;
    esac
done

echo "Using AMI: $AMI_ID ($OS)"

# --- 3. SELECT INSTANCE TYPE ---
# Offer common, size-differentiated types while retaining a custom option for
# types not included in the menu. AMI compatibility, architecture, quotas,
# and regional availability must still support the final INST_TYPE selection.
echo "Select Instance Type:"
TYPES=("t3.micro" "t3.small" "c7i-flex.large" "m7i-flex.large" "Enter Custom Type")
select CHOICE in "${TYPES[@]}"; do
    if [ "$CHOICE" == "Enter Custom Type" ]; then
        read -p "Type your instance type (e.g., c5.xlarge): " INST_TYPE
        break
    elif [ -z "$CHOICE" ]; then
        echo "Invalid selection."
    else
        INST_TYPE=$CHOICE
        break
    fi
done

# --- 4. SSH KEY CONFIGURATION ---
# AWS Key Pairs are passed to EC2 as --key-name and allow later SSH login with
# the private key. Alternatively, a public key can be injected through EC2
# user data, which runs as a shell script once when the Linux instance starts.
echo "How would you like to handle SSH keys?"
echo "1) Use existing AWS Key Pair"
echo "2) Inject local public key (~/.ssh/id_rsa.pub) via User Data"
read -p "Choice (1/2): " KEY_CHOICE

# Both variables are intentionally initialized empty. They are later appended
# to the launch command only when a valid key configuration is selected.
USER_DATA_PARAM=""
KEY_NAME_PARAM=""

if [ "$KEY_CHOICE" == "1" ]; then
    echo "Fetching AWS Key Pairs..."
    KEYS=$(aws ec2 describe-key-pairs --query 'KeyPairs[*].KeyName' --output text)
    select K_NAME in $KEYS; do
        # Quoting is deferred here because AWS CLI option variables are appended
        # as one or more shell words by the run-instances command below.
        KEY_NAME_PARAM="--key-name $K_NAME"
        break
    done
else
    read -p "Enter path to local public key [default: ~/.ssh/id_rsa.pub]: " PUB_KEY_PATH
    # Parameter expansion supplies the default only when the entered path is
    # empty. `-f` verifies that the supplied public-key file exists.
    PUB_KEY_PATH=${PUB_KEY_PATH:-~/.ssh/id_rsa.pub}
    
    if [ -f "$PUB_KEY_PATH" ]; then
        PUB_KEY_CONTENT=$(cat "$PUB_KEY_PATH")
        # EC2 executes this temporary user-data script at first boot on Linux.
        # It appends the public key to the SSH users used by Amazon Linux and
        # Ubuntu. The script may need editing for RHEL (which commonly uses
        # ec2-user), Windows, or a custom SSH account.
        cat <<EOF > user_data_script.sh
#!/bin/bash
echo "$PUB_KEY_CONTENT" >> /home/ec2-user/.ssh/authorized_keys
echo "$PUB_KEY_CONTENT" >> /home/ubuntu/.ssh/authorized_keys
EOF
        # AWS CLI reads user data from a local file with this file:// URI syntax.
        USER_DATA_PARAM="--user-data file://user_data_script.sh"
        echo "Local key will be injected via User Data."
    else
        echo "File not found! Proceeding without key injection."
    fi
fi

# --- 5. SECURITY GROUPS ---
# AWS requires at least one security group for the launch. This menu prints
# each security group's ID and name in JSON, but only stores the selected ID
# for the final run-instances call.
echo "Fetching Security Groups..."
SGS=$(aws ec2 describe-security-groups --query 'SecurityGroups[*].{ID:GroupId,Name:GroupName}' --output json)
select SG_JSON in $(echo "$SGS" | jq -c '.[]'); do
    SG_ID=$(echo "$SG_JSON" | jq -r '.ID')
    break
done

# --- 6. EXECUTION ---

echo "Launching $INST_TYPE instance..."
   # run-instances performs the billable EC2 launch. Every shell-quoted value
   # above is passed intact to AWS; $KEY_NAME_PARAM and $USER_DATA_PARAM are
   # intentionally unquoted so that each one contributes an AWS CLI option.
   aws ec2 run-instances \
        --image-id "$AMI_ID" \
        --instance-type "$INST_TYPE" \
        --security-group-ids "$SG_ID" \
        $KEY_NAME_PARAM \
        $USER_DATA_PARAM \
        --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=$INSTANCE_NAME}]" \
        --query 'Instances[].{
        Name: Tags[?Key==`Name`].Value | [0],
        ID: InstanceId,
        IP: PublicIpAddress,
        AZ: Placement.AvailabilityZone
    }' \
    --output table

# Cleanup is deliberately last and conditional, so the temporary public-key
# script does not remain in the repository directory after a launch attempt.
[ -f user_data_script.sh ] && rm user_data_script.sh

