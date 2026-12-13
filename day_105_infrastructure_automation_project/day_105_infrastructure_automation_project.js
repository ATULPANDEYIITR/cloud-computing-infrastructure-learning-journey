#!/usr/bin/env node
"use strict";

/**
 * Infrastructure Automation Project
 *
 * Generates a reusable Terraform and Ansible project.
 * Supports initialization, validation, planning, deployment,
 * configuration and infrastructure destruction.
 *
 * Requirements:
 * - Node.js 18+
 * - Terraform 1.5+
 * - AWS CLI
 * - Ansible
 *
 * Usage:
 * node infrastructure-automation.js init
 * node infrastructure-automation.js validate
 * node infrastructure-automation.js plan
 * node infrastructure-automation.js deploy
 * node infrastructure-automation.js configure
 * node infrastructure-automation.js destroy
 */

const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const { spawnSync } = require("node:child_process");

const PROJECT_NAME = "infrastructure-automation";
const ROOT = path.join(process.cwd(), PROJECT_NAME);

const FILES = {
  "versions.tf": `
terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}
`,
  "provider.tf": `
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
`,
  "variables.tf": `
variable "aws_region" {
  type    = string
  default = "ap-south-1"
}

variable "project_name" {
  type    = string
  default = "infrastructure-automation"
}

variable "environment" {
  type = string

  validation {
    condition     = contains(["development", "staging", "production"], var.environment)
    error_message = "Invalid environment."
  }
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}

variable "ssh_cidr" {
  type = string

  validation {
    condition     = can(cidrhost(var.ssh_cidr, 0))
    error_message = "Invalid SSH CIDR."
  }
}

variable "public_key" {
  type      = string
  sensitive = true
}
`,
  "main.tf": `
module "network" {
  source       = "./modules/network"
  project_name = var.project_name
}

module "compute" {
  source        = "./modules/compute"
  project_name  = var.project_name
  environment   = var.environment
  instance_type = var.instance_type
  subnet_id     = module.network.subnet_id
  vpc_id        = module.network.vpc_id
  ssh_cidr      = var.ssh_cidr
  public_key    = var.public_key
}
`,
  "outputs.tf": `
output "instance_public_ip" {
  value = module.compute.public_ip
}

output "instance_id" {
  value = module.compute.instance_id
}
`,
  "modules/network/main.tf": `
resource "aws_vpc" "main" {
  cidr_block           = "10.20.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "\${var.project_name}-vpc"
  }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.20.1.0/24"
  map_public_ip_on_launch = true

  tags = {
    Name = "\${var.project_name}-public-subnet"
  }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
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
`,
  "modules/network/variables.tf": `
variable "project_name" {
  type = string
}
`,
  "modules/network/outputs.tf": `
output "vpc_id" {
  value = aws_vpc.main.id
}

output "subnet_id" {
  value = aws_subnet.public.id
}
`,
  "modules/compute/main.tf": `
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
  name   = "\${var.project_name}-security-group"
  vpc_id = var.vpc_id

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.ssh_cidr]
  }

  ingress {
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
  key_name   = "\${var.project_name}-key"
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
    http_tokens = "required"
  }

  tags = {
    Name        = "\${var.project_name}-server"
    Environment = var.environment
  }
}
`,
  "modules/compute/variables.tf": `
variable "project_name" { type = string }
variable "environment" { type = string }
variable "instance_type" { type = string }
variable "subnet_id" { type = string }
variable "vpc_id" { type = string }
variable "ssh_cidr" { type = string }
variable "public_key" {
  type      = string
  sensitive = true
}
`,
  "modules/compute/outputs.tf": `
output "public_ip" {
  value = aws_instance.main.public_ip
}

output "instance_id" {
  value = aws_instance.main.id
}
`,
  "environments/development.tfvars": `
aws_region    = "ap-south-1"
environment   = "development"
project_name  = "infrastructure-automation"
instance_type = "t3.micro"
ssh_cidr      = "203.0.113.10/32"
`,
  "ansible/ansible.cfg": `
[defaults]
inventory = inventory.ini
host_key_checking = True
retry_files_enabled = False
timeout = 30

[privilege_escalation]
become = True
become_method = sudo
`,
  "ansible/inventory.ini": `
[application]
# Populate with a Terraform output address before execution.
`,
  "ansible/playbook.yml": `
---
- name: Configure application server
  hosts: application
  become: true
  gather_facts: true

  tasks:
    - name: Update package cache
      ansible.builtin.apt:
        update_cache: true
        cache_valid_time: 3600

    - name: Install server packages
      ansible.builtin.apt:
        name:
          - nginx
          - curl
          - ca-certificates
        state: present

    - name: Start and enable Nginx
      ansible.builtin.service:
        name: nginx
        state: started
        enabled: true

    - name: Configure application page
      ansible.builtin.copy:
        dest: /var/www/html/index.html
        content: |
          Infrastructure Automation
          Configured using Ansible.
        owner: root
        group: root
        mode: "0644"
`,
  ".gitignore": `
.terraform/
*.tfstate
*.tfstate.*
*.tfvars
!environments/*.example.tfvars
*.pem
*.key
.ansible/
*.retry
terraform.tfplan
`
};

class AutomationError extends Error {}

function ensureExecutable(name) {
  const result = spawnSync(
    process.platform === "win32" ? "where" : "which",
    [name],
    { encoding: "utf8" }
  );

  if (result.status !== 0) {
    throw new AutomationError(`${name} is not installed or unavailable in PATH.`);
  }
}

function createProject() {
  for (const [relative, content] of Object.entries(FILES)) {
    const destination = path.join(ROOT, relative);

    fs.mkdirSync(path.dirname(destination), { recursive: true });

    if (fs.existsSync(destination)) {
      console.log(`Preserving existing file: ${relative}`);
      continue;
    }

    fs.writeFileSync(destination, content.trim() + os.EOL, {
      encoding: "utf8",
      flag: "wx"
    });

    console.log(`Created ${relative}`);
  }

  console.log(`Project created at ${ROOT}`);
}

function run(command, args, options = {}) {
  const result = spawnSync(command, args, {
    cwd: ROOT,
    encoding: "utf8",
    timeout: options.timeout || 600000,
    env: process.env,
    shell: false,
    stdio: ["inherit", "pipe", "pipe"]
  });

  if (result.stdout) process.stdout.write(result.stdout);
  if (result.stderr) process.stderr.write(result.stderr);

  if (result.error) {
    throw new AutomationError(result.error.message);
  }

  if (result.status !== 0) {
    throw new AutomationError(`${command} failed with exit code ${result.status}.`);
  }

  return result.stdout.trim();
}

function validateFiles() {
  const required = [
    "main.tf",
    "provider.tf",
    "variables.tf",
    "outputs.tf",
    "modules/network/main.tf",
    "modules/compute/main.tf",
    "ansible/playbook.yml"
  ];

  for (const relative of required) {
    const file = path.join(ROOT, relative);

    if (!fs.existsSync(file) || !fs.statSync(file).isFile()) {
      throw new AutomationError(`Required file missing: ${relative}`);
    }
  }

  run("terraform", ["fmt", "-check", "-recursive"]);
  run("terraform", ["init", "-backend=false", "-input=false"]);
  run("terraform", ["validate"]);

  console.log("Validation successful.");
}

function terraformAction(action) {
  ensureExecutable("terraform");

  if (action !== "destroy") validateFiles();

  const args = [action, "-input=false"];

  const variables = path.join(ROOT, "environments", "development.tfvars");

  if (fs.existsSync(variables)) {
    args.push(`-var-file=${path.relative(ROOT, variables)}`);
  }

  if (action === "apply" || action === "destroy") {
    const publicKey = process.env.TF_VAR_public_key || "";

    if (!/^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp\d+)\s+/.test(publicKey)) {
      throw new AutomationError("A valid TF_VAR_public_key is required.");
    }

    if (publicKey.includes("PRIVATE KEY")) {
      throw new AutomationError("Private keys cannot be used as public keys.");
    }
  }

  // Terraform asks for explicit confirmation instead of automatically applying.
  run("terraform", args);
}

function configureAnsible() {
  ensureExecutable("ansible-playbook");

  const ip = run("terraform", [
    "output",
    "-raw",
    "instance_public_ip"
  ]);

  const parts = ip.split(".").map(Number);

  if (
    parts.length !== 4 ||
    parts.some(part => !Number.isInteger(part) || part < 0 || part > 255)
  ) {
    throw new AutomationError("Invalid Terraform IPv4 output.");
  }

  const inventory = path.join(ROOT, "ansible", "inventory.ini");

  fs.writeFileSync(
    inventory,
    `[application]\nserver ansible_host=${ip} ansible_user=ubuntu\n`,
    { encoding: "utf8" }
  );

  const playbook = path.join(ROOT, "ansible", "playbook.yml");

  run("ansible-playbook", [
    "-i", inventory,
    playbook,
    "--syntax-check"
  ]);

  run("ansible-playbook", ["-i", inventory, playbook]);
}

function main() {
  const actions = [
    "init",
    "validate",
    "plan",
    "deploy",
    "configure",
    "destroy"
  ];

  const action = process.argv[2];

  if (!actions.includes(action)) {
    console.error(`Usage: node infrastructure-automation.js ${actions.join("|")}`);
    process.exitCode = 2;
    return;
  }

  try {
    switch (action) {
      case "init":
        createProject();
        break;
      case "validate":
        validateFiles();
        break;
      case "plan":
        terraformAction("plan");
        break;
      case "deploy":
        terraformAction("apply");
        break;
      case "configure":
        configureAnsible();
        break;
      case "destroy":
        terraformAction("destroy");
        break;
    }
  } catch (error) {
    console.error(`ERROR: ${error.message}`);
    process.exitCode = 1;
  }
}

main();
