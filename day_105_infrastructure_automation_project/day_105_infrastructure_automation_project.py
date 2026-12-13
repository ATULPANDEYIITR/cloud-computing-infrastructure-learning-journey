#!/usr/bin/env python3
"""
Infrastructure Automation Project
Terraform infrastructure provisioning and Ansible configuration validation.

This program:
- Generates a reusable Terraform infrastructure project.
- Creates Terraform modules for networking and compute.
- Generates environment-specific Terraform configurations.
- Generates Ansible inventory, playbooks, and configuration.
- Validates generated infrastructure files.
- Executes Terraform and Ansible commands safely when requested.

Requirements:
    Python 3.10+
    Terraform CLI
    Ansible CLI (for configuration execution)

Usage:
    python infrastructure_automation.py init
    python infrastructure_automation.py validate
    python infrastructure_automation.py plan
    python infrastructure_automation.py deploy
    python infrastructure_automation.py configure
    python infrastructure_automation.py destroy
"""

from __future__ import annotations

import argparse
import json
import logging
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Optional

PROJECT_NAME = "infrastructure-automation"
PROJECT_ROOT = Path.cwd() / PROJECT_NAME

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s"
)

LOGGER = logging.getLogger("infrastructure_automation")


FILES = {
    "versions.tf": """
terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}
""",
    "provider.tf": """
provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = var.project_name
      Environment = var.environment
      ManagedBy   = "Terraform"
    }
  }
}
""",
    "variables.tf": """
variable "aws_region" {
  description = "AWS deployment region."
  type        = string
  default     = "ap-south-1"
}

variable "project_name" {
  description = "Project identifier."
  type        = string
  default     = "infrastructure-automation"
}

variable "environment" {
  description = "Deployment environment."
  type        = string

  validation {
    condition     = contains(["development", "staging", "production"], var.environment)
    error_message = "Environment must be development, staging, or production."
  }
}

variable "instance_type" {
  description = "EC2 instance type."
  type        = string
  default     = "t3.micro"
}

variable "ssh_cidr" {
  description = "Trusted CIDR allowed to access SSH."
  type        = string

  validation {
    condition     = can(cidrhost(var.ssh_cidr, 0))
    error_message = "ssh_cidr must be a valid IPv4 or IPv6 CIDR."
  }
}

variable "public_key" {
  description = "SSH public key content."
  type        = string
  sensitive   = true
}
""",
    "main.tf": """
module "network" {
  source = "./modules/network"

  project_name = var.project_name
}

module "compute" {
  source = "./modules/compute"

  project_name = var.project_name
  environment  = var.environment
  instance_type = var.instance_type
  subnet_id    = module.network.subnet_id
  vpc_id       = module.network.vpc_id
  ssh_cidr     = var.ssh_cidr
  public_key   = var.public_key
}
""",
    "outputs.tf": """
output "instance_public_ip" {
  description = "Public IP address of the EC2 instance."
  value       = module.compute.public_ip
}

output "instance_id" {
  description = "EC2 instance identifier."
  value       = module.compute.instance_id
}
""",
    "modules/network/main.tf": """
resource "aws_vpc" "main" {
  cidr_block           = "10.20.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project_name}-vpc"
  }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.20.1.0/24"
  map_public_ip_on_launch = true

  tags = {
    Name = "${var.project_name}-public-subnet"
  }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${var.project_name}-internet-gateway"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}
""",
    "modules/network/variables.tf": """
variable "project_name" {
  type = string
}
""",
    "modules/network/outputs.tf": """
output "vpc_id" {
  value = aws_vpc.main.id
}

output "subnet_id" {
  value = aws_subnet.public.id
}
""",
    "modules/compute/main.tf": """
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

resource "aws_security_group" "instance" {
  name        = "${var.project_name}-security-group"
  description = "Application server security group."
  vpc_id      = var.vpc_id

  ingress {
    description = "SSH from approved CIDR."
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.ssh_cidr]
  }

  ingress {
    description = "HTTP application traffic."
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_key_pair" "main" {
  key_name   = "${var.project_name}-key"
  public_key = var.public_key
}

resource "aws_instance" "main" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.instance_type
  subnet_id                   = var.subnet_id
  vpc_security_group_ids      = [aws_security_group.instance.id]
  key_name                    = aws_key_pair.main.key_name
  associate_public_ip_address = true

  root_block_device {
    encrypted   = true
    volume_size = 20
    volume_type = "gp3"
  }

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }

  tags = {
    Name        = "${var.project_name}-server"
    Environment = var.environment
  }
}
""",
    "modules/compute/variables.tf": """
variable "project_name" {
  type = string
}

variable "environment" {
  type = string
}

variable "instance_type" {
  type = string
}

variable "subnet_id" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "ssh_cidr" {
  type = string
}

variable "public_key" {
  type      = string
  sensitive = true
}
""",
    "modules/compute/outputs.tf": """
output "public_ip" {
  value = aws_instance.main.public_ip
}

output "instance_id" {
  value = aws_instance.main.id
}
""",
    "environments/development.tfvars": """
aws_region    = "ap-south-1"
environment   = "development"
project_name  = "infrastructure-automation"
instance_type = "t3.micro"
ssh_cidr      = "203.0.113.10/32"
""",
    "ansible/ansible.cfg": """
[defaults]
inventory = inventory.ini
host_key_checking = True
retry_files_enabled = False
interpreter_python = auto_silent
timeout = 30

[privilege_escalation]
become = True
become_method = sudo
""",
    "ansible/inventory.ini": """
[application]
# Replace with the actual Terraform output IP.
# Add hosts using: server ansible_host=PUBLIC_IP ansible_user=ubuntu
""",
    "ansible/playbook.yml": """
---
- name: Configure application infrastructure
  hosts: application
  become: true
  gather_facts: true

  tasks:
    - name: Update package cache
      ansible.builtin.apt:
        update_cache: true
        cache_valid_time: 3600

    - name: Install required packages
      ansible.builtin.apt:
        name:
          - nginx
          - curl
          - ca-certificates
        state: present

    - name: Ensure Nginx is enabled and running
      ansible.builtin.service:
        name: nginx
        state: started
        enabled: true

    - name: Create application health page
      ansible.builtin.copy:
        dest: /var/www/html/index.html
        content: |
          Infrastructure Automation
          Server configured using Ansible.
        owner: root
        group: root
        mode: "0644"
""",
    ".gitignore": """
.terraform/
*.tfstate
*.tfstate.*
*.tfvars
!environments/*.example.tfvars
*.pem
*.key
.ansible/
*.retry
crash.log
crash.*.log
terraform.tfplan
*.auto.tfvars
""",
    "README.md": """
# Infrastructure Automation

Terraform provisions reusable AWS networking and compute resources.
Ansible configures the provisioned Ubuntu server.

## Prerequisites

- Python 3.10+
- Terraform 1.5+
- AWS CLI with an authorized deployment identity
- Ansible
- SSH public/private key pair

## Setup

1. Run `python infrastructure_automation.py init`.
2. Configure AWS credentials using the AWS CLI.
3. Create an environment-specific `.tfvars` file.
4. Set the `TF_VAR_public_key` environment variable.
5. Set a trusted SSH CIDR address.
6. Run `python infrastructure_automation.py validate`.
7. Run `python infrastructure_automation.py plan`.
8. Review the plan and run `python infrastructure_automation.py deploy`.
9. Run `python infrastructure_automation.py configure`.

## Security

Terraform state can contain sensitive infrastructure information.
Store state remotely with encryption, access controls, and locking.
Never commit credentials or private keys.
Restrict SSH access to trusted networks.
Review infrastructure plans before applying them.

## Cleanup

Run `python infrastructure_automation.py destroy` after reviewing
the resources scheduled for deletion.
"""
}


class AutomationError(Exception):
    """Raised when infrastructure automation fails."""


def validate_environment() -> None:
    required = ["terraform"]
    missing = [tool for tool in required if shutil.which(tool) is None]

    if missing:
        raise AutomationError(
            "Required executables are missing: " + ", ".join(missing)
        )


def create_project() -> None:
    for relative_path, content in FILES.items():
        destination = PROJECT_ROOT / relative_path

        destination.parent.mkdir(parents=True, exist_ok=True)

        if destination.exists():
            LOGGER.warning("Preserving existing file: %s", destination)
            continue

        destination.write_text(content.strip() + "\n", encoding="utf-8")
        LOGGER.info("Created %s", destination.relative_to(PROJECT_ROOT))

    LOGGER.info("Project generated at %s", PROJECT_ROOT)


def run_command(
    command: list[str],
    cwd: Path,
    timeout: int = 600,
    sensitive_env: Optional[dict[str, str]] = None
) -> str:
    if not command or any("\x00" in item for item in command):
        raise AutomationError("Invalid command.")

    environment = os.environ.copy()
    if sensitive_env:
        environment.update(sensitive_env)

    LOGGER.info("Executing: %s", command[0])

    try:
        result = subprocess.run(
            command,
            cwd=cwd,
            env=environment,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False
        )
    except subprocess.TimeoutExpired as exc:
        raise AutomationError(
            f"Command timed out: {command[0]}"
        ) from exc
    except OSError as exc:
        raise AutomationError(
            f"Cannot execute {command[0]}: {exc}"
        ) from exc

    if result.stdout:
        print(result.stdout)

    if result.returncode != 0:
        LOGGER.error("%s", result.stderr)
        raise AutomationError(
            f"Command failed with exit code {result.returncode}."
        )

    return result.stdout


def validate_files() -> None:
    if not PROJECT_ROOT.is_dir():
        raise AutomationError("Project directory does not exist. Run init first.")

    required_files = [
        "main.tf",
        "provider.tf",
        "variables.tf",
        "outputs.tf",
        "modules/network/main.tf",
        "modules/compute/main.tf",
        "ansible/playbook.yml",
        "ansible/inventory.ini"
    ]

    missing = [
        item for item in required_files
        if not (PROJECT_ROOT / item).is_file()
    ]

    if missing:
        raise AutomationError("Missing project files: " + ", ".join(missing))

    terraform_files = list(PROJECT_ROOT.rglob("*.tf"))

    if not terraform_files:
        raise AutomationError("No Terraform configuration files found.")

    for path in terraform_files:
        content = path.read_text(encoding="utf-8")
        if not content.strip():
            raise AutomationError(f"Empty Terraform file: {path}")

    LOGGER.info("Project file validation successful.")

    run_command(
        ["terraform", "fmt", "-check", "-recursive"],
        PROJECT_ROOT
    )

    run_command(
        ["terraform", "init", "-backend=false", "-input=false"],
        PROJECT_ROOT
    )

    run_command(
        ["terraform", "validate"],
        PROJECT_ROOT
    )


def get_tfvars() -> Optional[str]:
    candidates = [
        PROJECT_ROOT / "environments" / "development.tfvars",
        PROJECT_ROOT / "terraform.tfvars"
    ]

    for candidate in candidates:
        if candidate.is_file():
            return str(candidate.relative_to(PROJECT_ROOT))

    return None


def terraform_action(action: str) -> None:
    validate_environment()

    if action != "destroy":
        validate_files()

    tfvars = get_tfvars()
    command = ["terraform", action, "-input=false"]

    if tfvars:
        command.append(f"-var-file={tfvars}")

    if action in {"apply", "destroy"}:
        public_key = os.environ.get("TF_VAR_public_key")

        if not public_key:
            raise AutomationError(
                "Set TF_VAR_public_key to your SSH public key content."
            )

        if "PRIVATE KEY" in public_key:
            raise AutomationError(
                "A private key must never be supplied as a Terraform public key."
            )

        if not re.match(r"^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp\d+)\s+", public_key):
            raise AutomationError("Invalid SSH public key format.")

        command.extend(["-auto-approve=false"])

    run_command(command, PROJECT_ROOT)


def configure_ansible() -> None:
    if shutil.which("ansible-playbook") is None:
        raise AutomationError("Ansible is not installed.")

    inventory = PROJECT_ROOT / "ansible" / "inventory.ini"

    if not inventory.is_file():
        raise AutomationError("Ansible inventory not found.")

    terraform_output = run_command(
        ["terraform", "output", "-raw", "instance_public_ip"],
        PROJECT_ROOT
    ).strip()

    if not re.fullmatch(r"\d{1,3}(?:\.\d{1,3}){3}", terraform_output):
        raise AutomationError("Terraform returned an invalid IPv4 address.")

    octets = [int(value) for value in terraform_output.split(".")]
    if any(value > 255 for value in octets):
        raise AutomationError("Invalid IPv4 address.")

    inventory.write_text(
        "[application]\n"
        f"server ansible_host={terraform_output} ansible_user=ubuntu\n",
        encoding="utf-8"
    )

    run_command(
        [
            "ansible-playbook",
            "-i", str(inventory),
            str(PROJECT_ROOT / "ansible" / "playbook.yml"),
            "--syntax-check"
        ],
        PROJECT_ROOT
    )

    run_command(
        [
            "ansible-playbook",
            "-i", str(inventory),
            str(PROJECT_ROOT / "ansible" / "playbook.yml")
        ],
        PROJECT_ROOT
    )


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Terraform and Ansible infrastructure automation."
    )

    parser.add_argument(
        "action",
        choices=[
            "init",
            "validate",
            "plan",
            "deploy",
            "configure",
            "destroy"
        ]
    )

    args = parser.parse_args()

    try:
        if args.action == "init":
            create_project()

        elif args.action == "validate":
            validate_files()

        elif args.action == "plan":
            terraform_action("plan")

        elif args.action == "deploy":
            terraform_action("apply")

        elif args.action == "configure":
            configure_ansible()

        elif args.action == "destroy":
            terraform_action("destroy")

        return 0

    except AutomationError as exc:
        LOGGER.error("%s", exc)
        return 1

    except KeyboardInterrupt:
        LOGGER.error("Operation interrupted.")
        return 130


if __name__ == "__main__":
    sys.exit(main())
