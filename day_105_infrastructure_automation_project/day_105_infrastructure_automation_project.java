import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Infrastructure Automation Project.
 *
 * Generates reusable Terraform modules and Ansible configuration files.
 *
 * Requirements:
 * Java 17+
 * Terraform 1.5+
 * AWS CLI
 * Ansible
 *
 * Execution:
 * javac InfrastructureAutomation.java
 * java InfrastructureAutomation init
 * java InfrastructureAutomation validate
 * java InfrastructureAutomation plan
 * java InfrastructureAutomation deploy
 * java InfrastructureAutomation configure
 * java InfrastructureAutomation destroy
 */
public class InfrastructureAutomation {

    private static final Path ROOT =
            Path.of("infrastructure-automation").toAbsolutePath();

    private static final Map<String, String> FILES =
            new LinkedHashMap<>();

    static {
        FILES.put("versions.tf", """
                terraform {
                  required_version = ">= 1.5.0"

                  required_providers {
                    aws = {
                      source  = "hashicorp/aws"
                      version = "~> 5.0"
                    }
                  }
                }
                """);

        FILES.put("provider.tf", """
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
                """);

        FILES.put("variables.tf", """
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
                    condition = contains(
                      ["development", "staging", "production"],
                      var.environment
                    )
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
                    condition = can(cidrhost(var.ssh_cidr, 0))
                    error_message = "Invalid SSH CIDR."
                  }
                }

                variable "public_key" {
                  type      = string
                  sensitive = true
                }
                """);

        FILES.put("main.tf", """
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
                """);

        FILES.put("outputs.tf", """
                output "instance_public_ip" {
                  value = module.compute.public_ip
                }

                output "instance_id" {
                  value = module.compute.instance_id
                }
                """);

        FILES.put("modules/network/main.tf", """
                resource "aws_vpc" "main" {
                  cidr_block           = "10.20.0.0/16"
                  enable_dns_support   = true
                  enable_dns_hostnames = true
                }

                resource "aws_subnet" "public" {
                  vpc_id                  = aws_vpc.main.id
                  cidr_block              = "10.20.1.0/24"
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
                  subnet_id      = aws_subnet.public.id
                  route_table_id = aws_route_table.public.id
                }
                """);

        FILES.put("modules/network/variables.tf", """
                variable "project_name" {
                  type = string
                }
                """);

        FILES.put("modules/network/outputs.tf", """
                output "vpc_id" {
                  value = aws_vpc.main.id
                }

                output "subnet_id" {
                  value = aws_subnet.public.id
                }
                """);

        FILES.put("modules/compute/main.tf", """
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
                  name   = "${var.project_name}-security-group"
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
                    http_tokens = "required"
                  }

                  tags = {
                    Name        = "${var.project_name}-server"
                    Environment = var.environment
                  }
                }
                """);

        FILES.put("modules/compute/variables.tf", """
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
                """);

        FILES.put("modules/compute/outputs.tf", """
                output "public_ip" {
                  value = aws_instance.main.public_ip
                }

                output "instance_id" {
                  value = aws_instance.main.id
                }
                """);

        FILES.put("environments/development.tfvars", """
                aws_region    = "ap-south-1"
                environment   = "development"
                project_name  = "infrastructure-automation"
                instance_type = "t3.micro"
                ssh_cidr      = "203.0.113.10/32"
                """);

        FILES.put("ansible/ansible.cfg", """
                [defaults]
                inventory = inventory.ini
                host_key_checking = True
                retry_files_enabled = False
                timeout = 30

                [privilege_escalation]
                become = True
                become_method = sudo
                """);

        FILES.put("ansible/inventory.ini", """
                [application]
                # Populate after Terraform deployment.
                """);

        FILES.put("ansible/playbook.yml", """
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

                    - name: Start Nginx
                      ansible.builtin.service:
                        name: nginx
                        state: started
                        enabled: true

                    - name: Create application page
                      ansible.builtin.copy:
                        dest: /var/www/html/index.html
                        content: "Configured using Ansible."
                        owner: root
                        group: root
                        mode: "0644"
                """);

        FILES.put(".gitignore", """
                .terraform/
                *.tfstate
                *.tfstate.*
                *.tfvars
                *.pem
                *.key
                .ansible/
                *.retry
                terraform.tfplan
                """);
    }

    private static void createProject() throws IOException {
        for (Map.Entry<String, String> entry : FILES.entrySet()) {
            Path destination = ROOT.resolve(entry.getKey());

            Files.createDirectories(destination.getParent());

            if (Files.exists(destination)) {
                System.out.println("Preserving " + entry.getKey());
                continue;
            }

            Files.writeString(
                    destination,
                    entry.getValue().strip() + System.lineSeparator(),
                    StandardCharsets.UTF_8
            );

            System.out.println("Created " + entry.getKey());
        }

        System.out.println("Project generated: " + ROOT);
    }

    private static String execute(
            List<String> command,
            int timeoutSeconds
    ) throws IOException, InterruptedException {

        ProcessBuilder builder = new ProcessBuilder(command);
        builder.directory(ROOT.toFile());
        builder.redirectErrorStream(true);

        Process process = builder.start();

        boolean completed = process.waitFor(
                timeoutSeconds,
                java.util.concurrent.TimeUnit.SECONDS
        );

        if (!completed) {
            process.destroyForcibly();
            throw new IOException("Command timed out: " + command.get(0));
        }

        String output = new String(
                process.getInputStream().readAllBytes(),
                StandardCharsets.UTF_8
        );

        System.out.print(output);

        if (process.exitValue() != 0) {
            throw new IOException(
                    "Command failed with exit code " + process.exitValue()
            );
        }

        return output.strip();
    }

    private static void validate() throws Exception {
        String[] required = {
                "main.tf",
                "provider.tf",
                "variables.tf",
                "outputs.tf",
                "modules/network/main.tf",
                "modules/compute/main.tf",
                "ansible/playbook.yml"
        };

        for (String file : required) {
            if (!Files.isRegularFile(ROOT.resolve(file))) {
                throw new IOException("Missing required file: " + file);
            }
        }

        execute(List.of("terraform", "fmt", "-check", "-recursive"), 120);
        execute(
                List.of("terraform", "init", "-backend=false", "-input=false"),
                600
        );
        execute(List.of("terraform", "validate"), 120);

        System.out.println("Validation successful.");
    }

    private static void terraform(String action) throws Exception {
        if (!action.equals("destroy")) {
            validate();
        }

        if (action.equals("apply") || action.equals("destroy")) {
            String publicKey = System.getenv("TF_VAR_public_key");

            if (publicKey == null ||
                    !publicKey.matches(
                            "^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp\\\\d+)\\\\s+.*"
                    )) {
                throw new IllegalArgumentException(
                        "A valid TF_VAR_public_key is required."
                );
            }

            if (publicKey.contains("PRIVATE KEY")) {
                throw new IllegalArgumentException(
                        "Private keys cannot be used as public keys."
                );
            }
        }

        execute(
                List.of(
                        "terraform",
                        action,
                        "-input=false",
                        "-var-file=environments/development.tfvars"
                ),
                1200
        );
    }

    private static void configure() throws Exception {
        String ip = execute(
                List.of(
                        "terraform",
                        "output",
                        "-raw",
                        "instance_public_ip"
                ),
                60
        );

        if (!ip.matches(
                "^(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])\\\\."
                        + "(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])\\\\."
                        + "(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])\\\\."
                        + "(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])$"
        )) {
            throw new IllegalArgumentException("Invalid IPv4 address.");
        }

        Path inventory = ROOT.resolve("ansible/inventory.ini");

        Files.writeString(
                inventory,
                "[application]" + System.lineSeparator()
                        + "server ansible_host=" + ip
                        + " ansible_user=ubuntu"
                        + System.lineSeparator(),
                StandardCharsets.UTF_8
        );

        execute(
                List.of(
                        "ansible-playbook",
                        "-i", inventory.toString(),
                        ROOT.resolve("ansible/playbook.yml").toString(),
                        "--syntax-check"
                ),
                120
        );

        execute(
                List.of(
                        "ansible-playbook",
                        "-i", inventory.toString(),
                        ROOT.resolve("ansible/playbook.yml").toString()
                ),
                1200
        );
    }

    public static void main(String[] args) {
        if (args.length != 1) {
            System.err.println(
                    "Usage: java InfrastructureAutomation "
                            + "init|validate|plan|deploy|configure|destroy"
            );
            System.exit(2);
        }

        try {
            switch (args[0]) {
                case "init" -> createProject();
                case "validate" -> validate();
                case "plan" -> terraform("plan");
                case "deploy" -> terraform("apply");
                case "configure" -> configure();
                case "destroy" -> terraform("destroy");
                default -> throw new IllegalArgumentException(
                        "Unsupported action: " + args[0]
                );
            }
        } catch (Exception error) {
            System.err.println("ERROR: " + error.getMessage());
            System.exit(1);
        }
    }
}
