#include <algorithm>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

#ifdef _WIN32
#include <windows.h>
#endif

namespace fs = std::filesystem;

class AutomationError : public std::runtime_error {
public:
    explicit AutomationError(const std::string& message)
        : std::runtime_error(message) {}
};

class InfrastructureAutomation {
private:
    const fs::path root = fs::current_path() / "infrastructure-automation";

    const std::map<std::string, std::string> files = {
        {"versions.tf", R"(
terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws = {
      source = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}
)"},
        {"provider.tf", R"(
provider "aws" {
  region = var.aws_region
  default_tags {
    tags = {
      Project = var.project_name
      Environment = var.environment
      ManagedBy = "Terraform"
    }
  }
}
)"},
        {"variables.tf", R"(
variable "aws_region" {
  type = string
  default = "ap-south-1"
}

variable "project_name" {
  type = string
  default = "infrastructure-automation"
}

variable "environment" {
  type = string
  validation {
    condition = contains(["development", "staging", "production"], var.environment)
    error_message = "Invalid environment."
  }
}

variable "instance_type" {
  type = string
  default = "t3.micro"
}

variable "ssh_cidr" {
  type = string
  validation {
    condition = can(cidrhost(var.ssh_cidr, 0))
    error_message = "Invalid SSH CIDR."
  }
}

variable "public_key" {
  type = string
  sensitive = true
}
)"},
        {"main.tf", R"(
module "network" {
  source = "./modules/network"
  project_name = var.project_name
}

module "compute" {
  source = "./modules/compute"
  project_name = var.project_name
  environment = var.environment
  instance_type = var.instance_type
  subnet_id = module.network.subnet_id
  vpc_id = module.network.vpc_id
  ssh_cidr = var.ssh_cidr
  public_key = var.public_key
}
)"},
        {"outputs.tf", R"(
output "instance_public_ip" {
  value = module.compute.public_ip
}

output "instance_id" {
  value = module.compute.instance_id
}
)"},
        {"modules/network/main.tf", R"(
resource "aws_vpc" "main" {
  cidr_block = "10.20.0.0/16"
  enable_dns_support = true
  enable_dns_hostnames = true
}

resource "aws_subnet" "public" {
  vpc_id = aws_vpc.main.id
  cidr_block = "10.20.1.0/24"
  map_public_ip_on_launch = true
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
  subnet_id = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}
)"},
        {"modules/network/variables.tf", R"(
variable "project_name" {
  type = string
}
)"},
        {"modules/network/outputs.tf", R"(
output "vpc_id" {
  value = aws_vpc.main.id
}

output "subnet_id" {
  value = aws_subnet.public.id
}
)"},
        {"modules/compute/main.tf", R"(
data "aws_ami" "ubuntu" {
  most_recent = true
  owners = ["099720109477"]

  filter {
    name = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name = "virtualization-type"
    values = ["hvm"]
  }
}

resource "aws_security_group" "instance" {
  name = "${var.project_name}-security-group"
  vpc_id = var.vpc_id

  ingress {
    from_port = 22
    to_port = 22
    protocol = "tcp"
    cidr_blocks = [var.ssh_cidr]
  }

  ingress {
    from_port = 80
    to_port = 80
    protocol = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port = 0
    to_port = 0
    protocol = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_key_pair" "main" {
  key_name = "${var.project_name}-key"
  public_key = var.public_key
}

resource "aws_instance" "main" {
  ami = data.aws_ami.ubuntu.id
  instance_type = var.instance_type
  subnet_id = var.subnet_id
  vpc_security_group_ids = [aws_security_group.instance.id]
  key_name = aws_key_pair.main.key_name
  associate_public_ip_address = true

  root_block_device {
    encrypted = true
    volume_size = 20
    volume_type = "gp3"
  }

  metadata_options {
    http_tokens = "required"
  }

  tags = {
    Name = "${var.project_name}-server"
    Environment = var.environment
  }
}
)"},
        {"modules/compute/variables.tf", R"(
variable "project_name" { type = string }
variable "environment" { type = string }
variable "instance_type" { type = string }
variable "subnet_id" { type = string }
variable "vpc_id" { type = string }
variable "ssh_cidr" { type = string }
variable "public_key" {
  type = string
  sensitive = true
}
)"},
        {"modules/compute/outputs.tf", R"(
output "public_ip" {
  value = aws_instance.main.public_ip
}

output "instance_id" {
  value = aws_instance.main.id
}
)"},
        {"environments/development.tfvars", R"(
aws_region = "ap-south-1"
environment = "development"
project_name = "infrastructure-automation"
instance_type = "t3.micro"
ssh_cidr = "203.0.113.10/32"
)"},
        {"ansible/ansible.cfg", R"(
[defaults]
inventory = inventory.ini
host_key_checking = True
retry_files_enabled = False
timeout = 30

[privilege_escalation]
become = True
become_method = sudo
)"},
        {"ansible/inventory.ini", R"(
[application]
# Generated automatically after Terraform deployment.
)"},
        {"ansible/playbook.yml", R"(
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

    - name: Install packages
      ansible.builtin.apt:
        name:
          - nginx
          - curl
          - ca-certificates
        state: present

    - name: Enable Nginx
      ansible.builtin.service:
        name: nginx
        state: started
        enabled: true

    - name: Create health page
      ansible.builtin.copy:
        dest: /var/www/html/index.html
        content: "Infrastructure configured with Ansible."
        owner: root
        group: root
        mode: "0644"
)"},
        {".gitignore", R"(
.terraform/
*.tfstate
*.tfstate.*
*.tfvars
*.pem
*.key
.ansible/
terraform.tfplan
)"}
    };

    static std::string quoteArgument(const std::string& argument) {
        std::string result = "\"";

        for (char character : argument) {
            if (character == '"') result += '\\';
            result += character;
        }

        result += '"';
        return result;
    }

    static bool validPublicKey(const std::string& key) {
        return key.rfind("ssh-ed25519 ", 0) == 0 ||
               key.rfind("ssh-rsa ", 0) == 0 ||
               key.rfind("ecdsa-sha2-nistp", 0) == 0;
    }

    static std::string environmentValue(const std::string& name) {
        const char* value = std::getenv(name.c_str());
        return value ? std::string(value) : "";
    }

    static void execute(const std::vector<std::string>& arguments) {
        if (arguments.empty()) {
            throw AutomationError("Empty command.");
        }

        std::string command;

        for (const auto& argument : arguments) {
            command += quoteArgument(argument) + " ";
        }

        std::cout << "Executing: " << arguments.front() << '\n';

        int status = std::system(command.c_str());

        if (status != 0) {
            throw AutomationError(
                "Command failed: " + arguments.front()
            );
        }
    }

    void createProject() const {
        for (const auto& [relative, content] : files) {
            fs::path destination = root / relative;

            fs::create_directories(destination.parent_path());

            if (fs::exists(destination)) {
                std::cout << "Preserving " << relative << '\n';
                continue;
            }

            std::ofstream output(destination);

            if (!output) {
                throw AutomationError("Cannot create " + relative);
            }

            output << content;
            output.close();

            if (!output) {
                throw AutomationError("Failed writing " + relative);
            }

            std::cout << "Created " << relative << '\n';
        }
    }

    void validate() const {
        const std::vector<std::string> required = {
            "main.tf",
            "provider.tf",
            "variables.tf",
            "outputs.tf",
            "modules/network/main.tf",
            "modules/compute/main.tf",
            "ansible/playbook.yml"
        };

        for (const auto& file : required) {
            if (!fs::is_regular_file(root / file)) {
                throw AutomationError("Missing file: " + file);
            }
        }

        execute({"terraform", "fmt", "-check", "-recursive"});
        execute({"terraform", "init", "-backend=false", "-input=false"});
        execute({"terraform", "validate"});

        std::cout << "Validation successful.\n";
    }

    void terraform(const std::string& action) const {
        if (action != "destroy") {
            validate();
        }

        std::vector<std::string> command = {
            "terraform", action, "-input=false",
            "-var-file=environments/development.tfvars"
        };

        if (action == "apply" || action == "destroy") {
            const std::string publicKey =
                environmentValue("TF_VAR_public_key");

            if (!validPublicKey(publicKey)) {
                throw AutomationError(
                    "Set TF_VAR_public_key to a valid SSH public key."
                );
            }
        }

        execute(command);
    }

    void configure() const {
        std::string inventoryPath =
            (root / "ansible/inventory.ini").string();

        std::string outputPath =
            (root / "terraform-output.txt").string();

        execute({
            "terraform", "output", "-raw", "instance_public_ip"
        });

        std::cout
            << "Retrieve the Terraform public IP and populate "
            << inventoryPath
            << " before running Ansible.\n";

        execute({
            "ansible-playbook",
            "-i", inventoryPath,
            (root / "ansible/playbook.yml").string(),
            "--syntax-check"
        });

        execute({
            "ansible-playbook",
            "-i", inventoryPath,
            (root / "ansible/playbook.yml").string()
        });
    }

public:
    void run(const std::string& action) const {
        if (action == "init") {
            createProject();
        } else if (action == "validate") {
            validate();
        } else if (action == "plan") {
            terraform("plan");
        } else if (action == "deploy") {
            terraform("apply");
        } else if (action == "destroy") {
            terraform("destroy");
        } else if (action == "configure") {
            configure();
        } else {
            throw AutomationError(
                "Supported actions: init, validate, plan, deploy, configure, destroy."
            );
        }
    }
};

int main(int argc, char* argv[]) {
    if (argc != 2) {
        std::cerr
            << "Usage: infrastructure_automation "
            << "init|validate|plan|deploy|configure|destroy\n";
        return 2;
    }

    try {
        InfrastructureAutomation automation;
        automation.run(argv[1]);
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "ERROR: " << error.what() << '\n';
        return 1;
    }
}
