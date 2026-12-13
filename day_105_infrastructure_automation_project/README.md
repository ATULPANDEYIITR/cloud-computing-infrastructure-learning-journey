# Infrastructure Automation Project

## 1. Project Overview

This project automates cloud infrastructure provisioning and system configuration using two infrastructure automation technologies:

- **Terraform:** Infrastructure as Code (IaC) for creating and managing cloud resources.
- **Ansible:** Configuration management for installing software, configuring services, and maintaining provisioned systems.

The project demonstrates a reusable, modular infrastructure architecture with automated validation, deployment lifecycle management, configuration execution, and operational monitoring.

The primary implementation targets Amazon Web Services (AWS), using Terraform modules to provision networking and compute resources and Ansible playbooks to configure Ubuntu servers.

## 2. Problem Statement

Manually creating cloud infrastructure and configuring servers introduces several operational challenges:

1. Repeated infrastructure configuration across environments.
2. Configuration inconsistencies between development, staging, and production.
3. Manual server installation and configuration.
4. Difficulty reproducing infrastructure after failures.
5. Limited visibility into infrastructure deployment history.
6. Security risks from unmanaged credentials and unrestricted network access.
7. Increased operational effort when managing multiple servers.

This project addresses these problems through reusable Terraform modules and repeatable Ansible automation.

## 3. Project Objectives

- Automate AWS infrastructure provisioning.
- Create reusable Terraform modules.
- Separate infrastructure configuration from application configuration.
- Support multiple deployment environments.
- Automate Ubuntu server configuration.
- Validate infrastructure before deployment.
- Maintain deployment and configuration execution records.
- Apply security controls to infrastructure resources.
- Provide consistent execution procedures across programming languages.

## 4. Technology Stack

| Technology | Purpose |
|---|---|
| Python 3 | Infrastructure project generation and automation |
| JavaScript / Node.js | JavaScript-based automation implementation |
| C++17 | Native infrastructure automation implementation |
| Java 17 | Object-oriented automation implementation |
| PostgreSQL | Deployment metadata and audit management |
| Terraform | Cloud infrastructure provisioning |
| Ansible | Server configuration management |
| AWS | Cloud infrastructure provider |
| Ubuntu 24.04 | Target operating system |
| Nginx | Web server |
| Git | Version control |

## 5. Architecture

The architecture separates infrastructure provisioning, system configuration, and deployment metadata management.

### Infrastructure workflow

1. Define infrastructure requirements.
2. Generate Terraform project files.
3. Initialize Terraform providers and modules.
4. Validate Terraform configurations.
5. Generate an infrastructure execution plan.
6. Review the execution plan.
7. Provision AWS resources.
8. Retrieve infrastructure outputs.
9. Generate Ansible inventory.
10. Validate Ansible playbooks.
11. Configure the provisioned server.
12. Record deployment and configuration outcomes.

### Architecture components

**Terraform root module**

Coordinates reusable infrastructure modules and defines deployment-level variables and outputs.

**Network module**

Creates:

- Virtual Private Cloud (VPC).
- Public subnet.
- Internet gateway.
- Public route table.
- Route table association.

**Compute module**

Creates:

- Ubuntu EC2 instance.
- Security group.
- SSH key-pair association.
- Encrypted EBS root volume.
- Instance metadata service configuration.

**Ansible configuration layer**

Performs:

- Package cache updates.
- Nginx installation.
- Supporting package installation.
- Service activation.
- Application landing-page configuration.

**PostgreSQL management layer**

Maintains:

- Environment definitions.
- Terraform module versions.
- Deployment records.
- Ansible execution records.
- Deployment status transitions.
- Infrastructure audit history.
- Operational reporting.

## 6. Terraform Implementation

Terraform uses a declarative configuration model.

Instead of defining every infrastructure operation procedurally, the developer describes the required infrastructure state.

Terraform calculates the changes necessary to achieve that state.

### Reusable module structure

The project uses two primary modules.

#### Network module

The network module encapsulates AWS networking resources.

Resources include:

- `aws_vpc`
- `aws_subnet`
- `aws_internet_gateway`
- `aws_route_table`
- `aws_route_table_association`

Its outputs expose the VPC and subnet identifiers.

#### Compute module

The compute module provisions an EC2 instance.

Resources include:

- `aws_instance`
- `aws_security_group`
- `aws_key_pair`

The module accepts configuration through input variables and exposes the instance identifier and public IP address.

### Terraform benefits

- Reusability.
- Consistent infrastructure definitions.
- Version-controlled configurations.
- Infrastructure change planning.
- Dependency management.
- Repeatable deployments.
- Environment separation.

### Terraform state considerations

Terraform state contains infrastructure metadata and can expose sensitive information.

Production deployments should use:

- Remote state storage.
- Encryption at rest.
- Restricted access permissions.
- State locking.
- State versioning.
- Separate state files for independent environments.

A production AWS deployment should use an appropriately secured remote backend rather than relying on local state files.

## 7. Ansible Implementation

Ansible configures the operating system and software after Terraform provisions the infrastructure.

The implementation uses declarative Ansible tasks.

### Configuration workflow

1. Retrieve the EC2 public IP from Terraform.
2. Add the server to the Ansible inventory.
3. Connect using SSH.
4. Gather system information.
5. Update the Ubuntu package cache.
6. Install Nginx and supporting packages.
7. Enable and start Nginx.
8. Configure the application landing page.

### Idempotency

Ansible modules such as `apt`, `service`, and `copy` support idempotent execution.

This means that repeated execution should maintain the requested system state without unnecessarily repeating changes.

### Ansible security

The implementation enables SSH host-key checking.

Production deployments should also implement:

- Dedicated automation accounts.
- SSH key rotation.
- Restricted sudo permissions.
- Ansible Vault for sensitive variables.
- Encrypted secret management.
- Controlled inventory access.
- Network-level access restrictions.

## 8. PostgreSQL Implementation

PostgreSQL provides an operational record of infrastructure automation activities.

It does not directly provision AWS resources. Terraform remains responsible for infrastructure provisioning, while Ansible remains responsible for configuration management.

### Database entities

| Table | Responsibility |
|---|---|
| environments | Stores cloud deployment environments |
| terraform_modules | Tracks reusable module versions |
| deployments | Stores infrastructure deployment records |
| ansible_executions | Tracks configuration execution |
| infrastructure_audit | Maintains operational audit history |

### Deployment lifecycle

The database supports the following deployment statuses:

- Pending
- Planning
- Planned
- Deploying
- Deployed
- Configuring
- Configured
- Failed
- Destroyed

Controlled transition functions prevent invalid status changes.

### Operational reporting

The `infrastructure_dashboard` view provides:

- Deployment identifiers.
- Environment names.
- Cloud regions.
- Terraform module versions.
- Deployment status.
- Infrastructure resource identifiers.
- Public IP addresses.
- Successful Ansible executions.
- Failed Ansible executions.

## 9. Project Directory Structure

After initialization, the generated infrastructure project contains:

    infrastructure-automation/
    |
    |-- versions.tf
    |-- provider.tf
    |-- variables.tf
    |-- main.tf
    |-- outputs.tf
    |-- .gitignore
    |
    |-- modules/
    |   |
    |   |-- network/
    |   |   |-- main.tf
    |   |   |-- variables.tf
    |   |   |-- outputs.tf
    |   |
    |   |-- compute/
    |       |-- main.tf
    |       |-- variables.tf
    |       |-- outputs.tf
    |
    |-- environments/
    |   |-- development.tfvars
    |
    |-- ansible/
        |-- ansible.cfg
        |-- inventory.ini
        |-- playbook.yml

The PostgreSQL implementation is provided separately as a database initialization script.

## 10. Execution Instructions

### Prerequisites

Install the following tools:

- Python 3.10 or later.
- Node.js 18 or later.
- C++17-compatible compiler.
- Java Development Kit 17 or later.
- Terraform 1.5 or later.
- AWS CLI.
- Ansible.
- PostgreSQL 15 or later.

Configure AWS credentials using an authorized AWS identity.

Example:

    aws configure

Verify the configuration:

    aws sts get-caller-identity

Generate an SSH key pair if one does not already exist:

    ssh-keygen -t ed25519 -f infrastructure-key

Use the public key file, not the private key.

### Python execution

Save the Python implementation as:

    infrastructure_automation.py

Initialize the project:

    python infrastructure_automation.py init

Validate:

    python infrastructure_automation.py validate

Plan:

    python infrastructure_automation.py plan

Deploy:

    python infrastructure_automation.py deploy

Configure:

    python infrastructure_automation.py configure

Destroy:

    python infrastructure_automation.py destroy

Set the public-key environment variable before deployment.

PowerShell:

    $env:TF_VAR_public_key = Get-Content .\infrastructure-key.pub -Raw

### JavaScript execution

Save the implementation as:

    infrastructure-automation.js

Initialize:

    node infrastructure-automation.js init

Validate:

    node infrastructure-automation.js validate

Plan:

    node infrastructure-automation.js plan

Deploy:

    node infrastructure-automation.js deploy

Configure:

    node infrastructure-automation.js configure

Destroy:

    node infrastructure-automation.js destroy

### C++17 execution

Save the implementation as:

    infrastructure_automation.cpp

Compile:

    g++ -std=c++17 -O2 -Wall -Wextra -pedantic infrastructure_automation.cpp -o infrastructure_automation

Initialize:

    ./infrastructure_automation init

Validate:

    ./infrastructure_automation validate

Plan:

    ./infrastructure_automation plan

Deploy:

    ./infrastructure_automation deploy

Configure:

    ./infrastructure_automation configure

Destroy:

    ./infrastructure_automation destroy

On Windows, execute the compiled `.exe` file instead.

### Java 17 execution

Save the implementation as:

    InfrastructureAutomation.java

Compile:

    javac InfrastructureAutomation.java

Initialize:

    java InfrastructureAutomation init

Validate:

    java InfrastructureAutomation validate

Plan:

    java InfrastructureAutomation plan

Deploy:

    java InfrastructureAutomation deploy

Configure:

    java InfrastructureAutomation configure

Destroy:

    java InfrastructureAutomation destroy

### PostgreSQL execution

Save the SQL implementation as:

    infrastructure_automation.sql

Execute:

    psql -U postgres -d postgres -f infrastructure_automation.sql

Inspect environments:

    SELECT *
    FROM infrastructure.environments;

Inspect Terraform modules:

    SELECT *
    FROM infrastructure.terraform_modules;

Inspect deployments:

    SELECT *
    FROM infrastructure.infrastructure_dashboard;

Inspect audit records:

    SELECT *
    FROM infrastructure.infrastructure_audit
    ORDER BY created_at DESC;

## 11. Validation and Testing

The project uses multiple validation layers.

### Terraform validation

Run:

    terraform fmt -check -recursive
    terraform init -backend=false
    terraform validate
    terraform plan

These commands check formatting, initialize providers, validate configuration structure, and generate an infrastructure execution plan.

### Ansible validation

Run:

    ansible-playbook -i inventory.ini playbook.yml --syntax-check

After validating syntax, test connectivity:

    ansible all -i inventory.ini -m ping

Execute the configuration:

    ansible-playbook -i inventory.ini playbook.yml

### PostgreSQL validation

Test the deployment lifecycle by:

1. Creating an environment.
2. Registering a Terraform module.
3. Creating a deployment record.
4. Performing valid status transitions.
5. Registering an Ansible execution.
6. Recording successful or failed host configuration.
7. Inspecting the audit history.

### Edge cases

The implementations account for:

- Missing required files.
- Invalid command-line arguments.
- Missing executables.
- Terraform validation failures.
- Invalid SSH public-key formats.
- Invalid IPv4 output.
- Missing Terraform outputs.
- Command execution failures.
- Command timeouts.
- Existing project files.
- Invalid deployment status transitions.
- Missing database records.
- Invalid Ansible host counts.
- Incomplete configuration executions.

## 12. Security Considerations

Security must be integrated into every infrastructure automation stage.

### Network security

- Restrict SSH ingress to trusted CIDR ranges.
- Expose only required application ports.
- Avoid unrestricted administrative access.
- Use private subnets for production workloads where possible.
- Introduce controlled outbound network access.

### Identity and access management

- Use least-privilege AWS IAM policies.
- Prefer temporary credentials and IAM roles.
- Avoid hardcoded cloud credentials.
- Restrict infrastructure deployment permissions.
- Separate development and production identities.

### Storage security

- Encrypt EBS volumes.
- Encrypt Terraform remote state.
- Restrict database access.
- Maintain backup and recovery procedures.
- Apply retention policies to audit records.

### Secret management

Never commit:

- AWS access keys.
- SSH private keys.
- Terraform state files.
- Database passwords.
- Ansible Vault passwords.
- Sensitive environment files.

Use an approved secret-management system for production workloads.

### Important production considerations

The generated AWS configuration is a development-oriented starting point.

Before production use:

- Replace the example SSH CIDR with an actual trusted network.
- Configure private networking and controlled ingress.
- Review security group rules.
- Implement a remote Terraform backend.
- Pin provider versions through a committed dependency lock file.
- Review IAM permissions.
- Configure monitoring and alerting.
- Implement backup and disaster recovery.
- Review infrastructure changes before applying them.

The example public subnet and public EC2 address are intended to demonstrate provisioning, not to represent a complete production security architecture.

## 13. Performance and Optimization

### Terraform

- Reuse modules instead of duplicating resources.
- Minimize unnecessary infrastructure changes.
- Separate environments and state.
- Use dependency-aware resource provisioning.
- Pin provider versions.
- Use targeted operations only for carefully justified recovery tasks.

### Ansible

- Use declarative modules.
- Avoid unnecessary shell commands.
- Use package cache validity settings.
- Apply configuration to hosts in parallel when appropriate.
- Separate playbooks by operational responsibility.
- Use Ansible facts only when needed.

### PostgreSQL

- Use indexes on deployment identifiers and status columns.
- Use foreign keys for relational integrity.
- Use transactions for controlled deployment updates.
- Use JSONB for structured audit metadata.
- Use filtered aggregate counts for operational reporting.

## 14. Complexity Analysis

Infrastructure automation does not have the same complexity characteristics as a conventional in-memory algorithm.

The following estimates describe the management operations.

| Operation | Approximate Complexity |
|---|---|
| Generate project files | O(F) |
| Validate required files | O(F) |
| Read Terraform configurations | O(F + C) |
| Generate Terraform plan | Depends on resource graph and provider APIs |
| Provision infrastructure | Depends on cloud resources and provider response times |
| Configure Ansible hosts | Depends on host count and task execution time |
| Retrieve deployment by indexed ID | O(log N) |
| Retrieve indexed deployment status | O(log N + K) |
| Write deployment audit record | O(log N) with indexed references |

Where:

- F = number of project files.
- C = total configuration content size.
- N = number of database records.
- K = number of matching deployment records.

Terraform and Ansible execution time is primarily affected by network latency, provider API response times, resource dependencies, and the number of managed hosts.

## 15. Limitations and Future Enhancements

Potential future enhancements include:

1. Support for Microsoft Azure and Google Cloud Platform.
2. Kubernetes cluster provisioning.
3. Reusable database and storage modules.
4. Private networking and NAT gateways.
5. Remote Terraform state management.
6. Terraform policy enforcement using automated policy checks.
7. Ansible Vault integration.
8. Infrastructure drift detection.
9. Prometheus and Grafana monitoring.
10. CI/CD integration through GitHub Actions or GitLab CI.
11. Automated infrastructure security scanning.
12. Deployment notifications.
13. Blue-green deployment support.
14. Automated disaster recovery.
15. Infrastructure cost estimation and reporting.

## 16. Expected Outcome

The project provides a structured infrastructure automation workflow in which Terraform handles cloud resource provisioning and Ansible handles system configuration.

The four programming-language implementations independently generate and manage the automation project, while PostgreSQL provides deployment tracking and audit capabilities.

The resulting architecture demonstrates Infrastructure as Code, reusable modules, declarative configuration management, operational validation, security awareness, and deployment lifecycle management.
