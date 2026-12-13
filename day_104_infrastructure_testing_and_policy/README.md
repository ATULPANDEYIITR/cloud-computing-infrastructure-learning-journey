# Infrastructure Testing and Policy-as-Code

## 1. Project Overview

This project implements an automated infrastructure validation and security policy enforcement system.

It evaluates infrastructure configurations against predefined operational, security, and compliance requirements.

The objective is to identify insecure infrastructure configurations before deployment and provide consistent validation across multiple programming languages and database environments.

The project provides six independent implementations:

1. Python 3
2. JavaScript (Node.js)
3. C++17
4. Java 17
5. PostgreSQL
6. README documentation

All implementations evaluate the same infrastructure resource model and enforce equivalent validation rules.

## 2. Problem Statement

Infrastructure environments frequently contain configuration errors that can introduce security vulnerabilities and operational risks.

Common problems include:

- Missing resource ownership information.
- Incorrect environment classification.
- Publicly accessible databases.
- Publicly accessible storage.
- Unencrypted database and storage resources.
- Exposed administrative network ports.
- Unapproved network ports.
- Duplicate resource identifiers.
- Invalid network port configurations.
- Inconsistent security policies.

Manual infrastructure reviews are difficult to scale and may produce inconsistent results.

This project introduces automated infrastructure testing through policy-as-code.

Infrastructure configurations are represented as structured JSON documents and evaluated against predefined security policies.

## 3. Supported Infrastructure Resources

The validator supports four resource categories:

| Resource | Description |
|---|---|
| Compute | Virtual machines and compute instances |
| Database | Relational and other database services |
| Storage | Object and block storage resources |
| Network | Network infrastructure resources |

## 4. Input Data Structure

The input is a JSON document containing an array of infrastructure resources.

Example:

    {
      "resources": [
        {
          "id": "compute-001",
          "type": "compute",
          "tags": {
            "owner": "security-team",
            "environment": "production"
          },
          "public_access": false,
          "encryption_enabled": true,
          "open_ports": [443]
        },
        {
          "id": "database-001",
          "type": "database",
          "tags": {
            "owner": "database-team",
            "environment": "production"
          },
          "public_access": true,
          "encryption_enabled": false,
          "open_ports": [5432, 22]
        }
      ]
    }

### Input fields

| Field | Data type | Description |
|---|---|---|
| id | String | Unique infrastructure resource identifier |
| type | String | Infrastructure resource category |
| tags | Object | Resource ownership and environment metadata |
| tags.owner | String | Responsible team or resource owner |
| tags.environment | String | Deployment environment |
| public_access | Boolean | Whether public access is enabled |
| encryption_enabled | Boolean | Whether encryption is enabled |
| open_ports | Array | Configured network ports |

## 5. Policy-as-Code Rules

The system implements the following policies.

### Policy 1: Required Resource Tags

Every resource must contain:

- owner
- environment

Missing or empty values produce an error.

### Policy 2: Environment Validation

Supported environments:

- development
- staging
- production

Any other environment produces an error.

### Policy 3: Public Resource Exposure

Database and storage resources must not be publicly accessible.

Violation severity: ERROR.

### Policy 4: Production Security

Production resources must not be publicly accessible.

Violation severity: ERROR.

### Policy 5: Encryption Enforcement

Database and storage resources must have encryption enabled.

Violation severity: ERROR.

### Policy 6: Administrative Port Restrictions

The following ports are prohibited:

| Port | Service | Policy |
|---|---|---|
| 22 | SSH | Prohibited |
| 3389 | RDP | Prohibited |

Violation severity: ERROR.

### Policy 7: Approved Network Ports

The default approved ports are:

- 80: HTTP
- 443: HTTPS

Other valid ports require explicit security approval.

Violation severity: WARNING.

### Policy 8: Duplicate Port Detection

Repeated port entries generate warnings.

### Policy 9: Resource Identifier Validation

Resource identifiers must be non-empty and unique.

Duplicate identifiers produce errors.

### Policy 10: Configuration Type Validation

The validator checks the data types of:

- Resource identifiers.
- Resource categories.
- Tags.
- Public access settings.
- Encryption settings.
- Network port arrays.

Invalid configuration types produce errors.

## 6. Validation Architecture

The implementation follows a common validation architecture.

Input Configuration
    |
    v
JSON Parsing
    |
    v
Input Structure Validation
    |
    v
Resource Identification
    |
    v
Policy Evaluation
    |
    v
Security Finding Generation
    |
    v
Compliance Classification
    |
    v
JSON Validation Report

### Validation outcomes

| Result | Meaning |
|---|---|
| PASSED | No policy errors detected |
| FAILED | At least one policy error detected |
| INPUT_ERROR | Invalid input or execution failure |

Warnings do not independently cause a failed validation.

## 7. Python Implementation

### Requirements

- Python 3.9 or later.
- Standard Python libraries.

No external packages are required.

### Execution

Save the implementation as:

    infrastructure_validator.py

Execute:

    python infrastructure_validator.py infrastructure.json

### Characteristics

- Object-oriented validation.
- Native JSON processing.
- Structured findings.
- Explicit input validation.
- Duplicate resource detection.
- Non-zero exit codes for failed validation.

## 8. JavaScript Implementation

### Requirements

- Node.js 18 or later.

No external packages are required.

### Execution

Save the implementation as:

    infrastructure_validator.js

Execute:

    node infrastructure_validator.js infrastructure.json

### Characteristics

- ES6 classes.
- Native JSON parsing.
- Set-based duplicate detection.
- Strict data type validation.
- Structured error reporting.
- Node.js filesystem operations.

## 9. C++17 Implementation

### Requirements

- C++17-compatible compiler.
- nlohmann/json library.

### Compilation

Save the implementation as:

    infrastructure_validator.cpp

Compile:

    g++ -std=c++17 -O2 -Wall -Wextra infrastructure_validator.cpp -o infrastructure_validator

The nlohmann/json header must be available in the compiler's include path.

### Execution

    ./infrastructure_validator infrastructure.json

On Windows:

    infrastructure_validator.exe infrastructure.json

### Characteristics

- Strongly typed validation.
- Standard template library containers.
- Set-based duplicate detection.
- Structured JSON output.
- Filesystem-based input validation.
- C++17 compatibility.

## 10. Java 17 Implementation

### Requirements

- Java Development Kit 17.
- Jackson Databind 2.18.2.

### Dependency

Maven dependency:

    com.fasterxml.jackson.core:jackson-databind:2.18.2

### Compilation

Save the implementation as:

    InfrastructureValidator.java

Compile with Jackson libraries available in the classpath:

    javac -cp "jackson-databind-2.18.2.jar:jackson-core-2.18.2.jar:jackson-annotations-2.18.2.jar" InfrastructureValidator.java

### Execution

Linux:

    java -cp ".:jackson-databind-2.18.2.jar:jackson-core-2.18.2.jar:jackson-annotations-2.18.2.jar" InfrastructureValidator infrastructure.json

Windows PowerShell:

    java -cp ".;jackson-databind-2.18.2.jar;jackson-core-2.18.2.jar;jackson-annotations-2.18.2.jar" InfrastructureValidator infrastructure.json

### Characteristics

- Java 17 language features.
- Jackson JSON processing.
- Collection-based validation.
- Strong input type checking.
- Structured validation results.

## 11. PostgreSQL Implementation

### Requirements

- PostgreSQL 14 or later.
- JSONB support.
- PL/pgSQL.

### Execution

Save the implementation as:

    infrastructure_validator.sql

Execute:

    psql -U postgres -d infrastructure_db -f infrastructure_validator.sql

### Database components

The SQL implementation creates:

1. infrastructure_resources
2. infrastructure_policies
3. infrastructure_findings
4. validate_infrastructure()
5. run_infrastructure_audit()
6. infrastructure_compliance_summary
7. infrastructure_security_report

### Example queries

Run configuration validation:

    SELECT *
    FROM infrastructure_security.validate_infrastructure(
        '[
          {
            "id": "database-001",
            "type": "database",
            "tags": {
              "owner": "database-team",
              "environment": "production"
            },
            "public_access": true,
            "encryption_enabled": false,
            "open_ports": [5432, 22]
          }
        ]'::JSONB
    );

View compliance statistics:

    SELECT *
    FROM infrastructure_security.infrastructure_compliance_summary;

View detected security violations:

    SELECT *
    FROM infrastructure_security.infrastructure_security_report;

Run the audit against stored infrastructure:

    SELECT *
    FROM infrastructure_security.run_infrastructure_audit();

The SQL implementation separates resource storage, policy configuration, validation logic, and finding management.

## 12. Expected Output

A successful validation produces a report similar to:

    {
      "status": "FAILED",
      "total_resources": 2,
      "total_findings": 4,
      "errors": 4,
      "warnings": 0,
      "findings": [
        {
          "resource_id": "database-001",
          "code": "PUBLIC_RESOURCE_EXPOSURE",
          "severity": "ERROR",
          "message": "Database and storage resources must not be publicly accessible."
        },
        {
          "resource_id": "database-001",
          "code": "PUBLIC_PRODUCTION_RESOURCE",
          "severity": "ERROR",
          "message": "Production resources must not be publicly accessible."
        },
        {
          "resource_id": "database-001",
          "code": "ENCRYPTION_REQUIRED",
          "severity": "ERROR",
          "message": "Database and storage resources require encryption."
        },
        {
          "resource_id": "database-001",
          "code": "ADMIN_PORT_EXPOSED",
          "severity": "ERROR",
          "message": "Administrative port 22 must not be exposed."
        }
      ]
    }

## 13. Automated Testing Scenarios

The following test scenarios should be evaluated.

| Test | Input condition | Expected result |
|---|---|---|
| T01 | Fully compliant compute resource | PASSED |
| T02 | Missing owner tag | FAILED |
| T03 | Missing environment tag | FAILED |
| T04 | Invalid environment | FAILED |
| T05 | Public database | FAILED |
| T06 | Public storage | FAILED |
| T07 | Public production compute | FAILED |
| T08 | Unencrypted database | FAILED |
| T09 | Unencrypted storage | FAILED |
| T10 | Exposed SSH port | FAILED |
| T11 | Exposed RDP port | FAILED |
| T12 | Unapproved network port | PASSED with warning |
| T13 | Duplicate network port | PASSED with warning |
| T14 | Invalid port number | FAILED |
| T15 | Duplicate resource identifier | FAILED |
| T16 | Invalid resource category | FAILED |
| T17 | Invalid JSON structure | INPUT_ERROR |
| T18 | Empty resource array | PASSED |

## 14. Security Considerations

The validator incorporates multiple defensive checks.

### Input validation

- Validates JSON document structure.
- Validates resource categories.
- Validates required metadata.
- Rejects invalid port values.
- Limits resource counts.
- Limits input file size in executable implementations.

### Infrastructure security

- Prevents publicly accessible database resources.
- Prevents publicly accessible storage resources.
- Restricts public production resources.
- Enforces encryption requirements.
- Detects exposed administrative ports.

### Operational security

- Generates structured security findings.
- Separates errors from warnings.
- Uses non-zero process exit codes.
- Detects duplicate identifiers.
- Avoids executing infrastructure configuration as code.

### Important deployment consideration

This project validates declared configuration values.

It does not independently inspect live cloud infrastructure, verify effective firewall rules, confirm encryption at the cloud-provider level, or establish actual network reachability.

Production deployments should integrate cloud-provider APIs, infrastructure state inspection, IAM analysis, and network security testing.

## 15. CI/CD Integration

The validator can be integrated into a CI/CD pipeline.

Recommended workflow:

1. Developer modifies infrastructure configuration.
2. Changes are committed to version control.
3. CI/CD pipeline retrieves the configuration.
4. Infrastructure validation executes.
5. Security findings are generated.
6. Pipeline evaluates the exit code.
7. Failed validation blocks deployment.
8. Approved configurations proceed to deployment.

### Example GitHub Actions workflow

Save as:

    .github/workflows/infrastructure-validation.yml

    name: Infrastructure Policy Validation

    on:
      push:
        branches: [main]
      pull_request:
        branches: [main]

    permissions:
      contents: read

    jobs:
      validate:
        runs-on: ubuntu-latest

        steps:
          - name: Checkout repository
            uses: actions/checkout@v4

          - name: Configure Python
            uses: actions/setup-python@v5
            with:
              python-version: "3.12"

          - name: Validate infrastructure
            run: |
              python infrastructure_validator.py infrastructure.json

The pipeline fails automatically when the validator returns exit code 1.

For production use, pin GitHub Actions to verified full commit SHAs and add dependency and workflow security checks.

## 16. Complexity Analysis

Let:

- N = Number of infrastructure resources.
- P = Average number of ports per resource.
- T = Number of required tags.

### Time Complexity

Resource validation:

    O(N * (T + P))

Duplicate resource identifier detection:

    O(N) average

Duplicate port detection:

    O(P) average per resource

Overall expected complexity:

    O(N * (T + P))

Since the required tag count is constant, the practical complexity is:

    O(N * P)

### Space Complexity

Resource identifier tracking:

    O(N)

Port tracking:

    O(P)

Findings storage:

    O(F)

Where F represents the number of generated findings.

Total auxiliary and reporting space:

    O(N + P + F)

The implementation uses hash-based or tree-based collections to reduce repeated searches.

## 17. Technical Limitations

The current policy engine uses predefined rules.

It does not implement:

- Native Terraform plan evaluation.
- AWS Config integration.
- Azure Policy integration.
- Google Cloud Organization Policy.
- Kubernetes admission controllers.
- Open Policy Agent Rego evaluation.
- Checkov integration.
- Trivy infrastructure scanning.
- Real-time cloud resource discovery.
- Automated remediation.
- Dynamic risk scoring.

The SQL implementation uses a separate database validation workflow and stores findings for reporting.

The executable implementations process JSON documents independently.

## 18. Future Enhancements

Potential extensions include:

1. Terraform plan validation.
2. Open Policy Agent integration.
3. Rego policy definitions.
4. Kubernetes manifest security testing.
5. Cloud IAM permission analysis.
6. Container image security validation.
7. Secrets detection.
8. Infrastructure drift detection.
9. Automated compliance reporting.
10. CIS Benchmark mapping.
11. ISO 27001 control mapping.
12. NIST Cybersecurity Framework mapping.
13. SOC 2 evidence generation.
14. Automated remediation workflows.
15. Policy version management.
16. Security dashboards and historical trends.

## 19. Learning Outcomes

This project demonstrates practical concepts in:

- Infrastructure as Code.
- Policy-as-Code.
- Infrastructure security.
- Configuration validation.
- Automated testing.
- Secure software engineering.
- JSON processing.
- PostgreSQL JSONB.
- PL/pgSQL.
- CI/CD integration.
- Compliance monitoring.
- Security findings management.
- Cross-language software implementation.

## 20. Project Objective

The central objective is to establish a repeatable, automated, and language-independent infrastructure security validation process.

By evaluating infrastructure configurations against explicit policies before deployment, organizations can identify security weaknesses early, improve configuration consistency, reduce manual review effort, and establish stronger infrastructure governance.

The six implementations provide a common foundation for infrastructure testing and policy-as-code experimentation across application development, database systems, and DevOps environments.
