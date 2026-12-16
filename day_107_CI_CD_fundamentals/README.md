# CI/CD Fundamentals: Continuous Integration and Continuous Delivery

## 1. Project Overview

This project demonstrates the fundamental concepts of Continuous Integration (CI) and Continuous Delivery/Deployment (CD) through four independent programming implementations and a PostgreSQL implementation.

The project simulates an automated software delivery pipeline consisting of:

1. Source code build.
2. Automated testing.
3. Application packaging.
4. Deployment.
5. Pipeline execution reporting.

The same underlying workflow is implemented using:

- Python 3
- JavaScript (Node.js)
- C++17
- Java 17
- PostgreSQL

Each implementation can execute independently.

## 2. Understanding CI/CD

### Continuous Integration

Continuous Integration is the practice of frequently integrating code changes into a shared repository.

Each integration can trigger automated processes such as:

- Source code validation.
- Compilation and building.
- Unit testing.
- Integration testing.
- Security checks.
- Quality checks.

The objective is to identify software defects early.

### Continuous Delivery

Continuous Delivery extends Continuous Integration by preparing validated software for deployment.

A successful pipeline produces a deployment-ready artifact.

Production deployment may require an additional approval or authorization.

### Continuous Deployment

Continuous Deployment automatically releases successfully validated changes into production without requiring a separate manual release approval.

This project simulates deployment. It does not connect to an actual production server.

## 3. Pipeline Architecture

The project uses the following execution sequence:

Source
  |
  v
BUILD
  |
  v
AUTOMATED TESTING
  |
  v
PACKAGE ARTIFACT
  |
  v
DEPLOYMENT
  |
  v
PIPELINE REPORT

A failure in any mandatory stage prevents subsequent stages from executing.

## 4. Implementation Details

### Build Stage

The build stage creates an application artifact containing:

- Application name.
- Application version.
- Deployment environment.
- Artifact checksum.

Python, JavaScript, and Java use SHA-256 for artifact integrity identification.

The C++ implementation uses the standard library hash function for a demonstration checksum. It is not cryptographically secure.

The PostgreSQL implementation uses the pgcrypto extension's SHA-256 digest function.

### Testing Stage

The automated testing stage simulates four validation checks:

1. Unit testing.
2. Integration testing.
3. Security validation.
4. Configuration validation.

The pipeline proceeds only when every check passes.

A command-line option allows intentional test failure to demonstrate pipeline failure handling.

### Packaging Stage

The packaging stage changes the artifact status from CREATED to READY.

An artifact must be ready before deployment is permitted.

### Deployment Stage

The deployment stage records the target environment.

Three environments are supported:

- Development
- Staging
- Production

The deployment is simulated. No external infrastructure is modified.

### Reporting Stage

Every execution generates a pipeline report.

The report contains:

- Pipeline identifier.
- Deployment environment.
- Pipeline status.
- Executed stages.
- Stage messages.
- Artifact information.

The Python, JavaScript, and Java implementations generate JSON reports.

The C++ implementation generates a simplified JSON report.

The PostgreSQL implementation stores execution information in relational tables and provides a reporting view.

## 5. Project Structure

The project can be organized as follows:

    cicd-fundamentals/
    |
    |-- cicd_pipeline.py
    |-- cicd_pipeline.js
    |-- cicd_pipeline.cpp
    |-- CICDPipeline.java
    |-- cicd_pipeline.sql
    |-- README.md
    |
    |-- cicd_report.json

The report file is generated when a programming-language implementation runs successfully or encounters a handled pipeline failure.

## 6. Execution Instructions

### Python 3

Requirements:

- Python 3.9 or newer.
- No external packages required.

Run:

    python cicd_pipeline.py

Select staging:

    python cicd_pipeline.py --environment staging

Select production:

    python cicd_pipeline.py --environment production

Simulate testing failure:

    python cicd_pipeline.py --fail-tests

### JavaScript

Requirements:

- Node.js 18 or newer.
- No external npm packages required.

Run:

    node cicd_pipeline.js

Select development:

    node cicd_pipeline.js --environment development

Select production:

    node cicd_pipeline.js --environment production

Simulate testing failure:

    node cicd_pipeline.js --fail-tests

### C++17

Requirements:

- C++17-compatible compiler.
- GCC, Clang, or MSVC.

Compile using GCC:

    g++ -std=c++17 -O2 -Wall -Wextra cicd_pipeline.cpp -o cicd_pipeline

Run:

    ./cicd_pipeline

Select staging:

    ./cicd_pipeline --environment staging

Select production:

    ./cicd_pipeline --environment production

Simulate testing failure:

    ./cicd_pipeline --fail-tests

On Windows PowerShell:

    .\cicd_pipeline.exe --environment staging

### Java 17

Requirements:

- Java Development Kit 17.
- No external libraries required.

Compile:

    javac CICDPipeline.java

Run:

    java CICDPipeline

Select staging:

    java CICDPipeline --environment staging

Select production:

    java CICDPipeline --environment production

Simulate testing failure:

    java CICDPipeline --fail-tests

### PostgreSQL

Requirements:

- PostgreSQL 13 or newer.
- Permission to create tables, functions, and views.
- pgcrypto extension.

Connect to PostgreSQL:

    psql -U postgres -d cicd_database

Enable pgcrypto:

    CREATE EXTENSION IF NOT EXISTS pgcrypto;

Execute the SQL script:

    \i cicd_pipeline.sql

The SQL script creates the database objects, executes example pipelines, and displays pipeline reports.

The executing database user must have permission to create the required extension if it is not already installed.

## 7. Input Validation and Error Handling

The implementations include the following checks:

| Validation | Purpose |
|---|---|
| Environment validation | Prevents unsupported deployment environments |
| Argument validation | Rejects unknown command-line arguments |
| Build validation | Ensures an artifact exists before testing |
| Testing validation | Prevents failed tests from reaching packaging |
| Packaging validation | Blocks deployment of unprepared artifacts |
| Pipeline status | Records successful and unsuccessful executions |
| Report error handling | Handles report-generation failures |
| SQL constraints | Enforces valid database values |
| Foreign keys | Maintains relationships between pipeline records |

A failed pipeline exits with a nonzero status.

Exit codes:

- 0: Successful execution.
- 1: Pipeline execution failure.
- 2: Configuration or argument error.

## 8. Sample Execution

Successful execution:

    Pipeline started
    BUILD: SUCCESS
    TEST: SUCCESS
    PACKAGE: SUCCESS
    DEPLOY: SUCCESS

    ========== PIPELINE SUMMARY ==========
    Environment : staging
    Status      : SUCCESS
    Stages      : 4
    ======================================

Failed execution:

    Pipeline started
    BUILD: SUCCESS
    TEST: FAILED
    Pipeline stopped: Automated tests failed.

    ========== PIPELINE SUMMARY ==========
    Environment : staging
    Status      : FAILED
    Stages      : 2
    ======================================

The failed execution does not proceed to packaging or deployment.

## 9. Complexity Analysis

Let:

- N represent the number of automated tests.
- S represent the number of pipeline stages.
- A represent the size of the application artifact.

| Operation | Time Complexity | Space Complexity |
|---|---|---|
| Environment validation | O(1) | O(1) |
| Build simulation | O(A) | O(A) |
| Automated testing | O(N) | O(N) |
| Packaging | O(1) | O(1) |
| Deployment simulation | O(1) | O(1) |
| Report generation | O(S) | O(S) |

Overall:

Time Complexity: O(A + N + S)

Space Complexity: O(A + N + S)

Cryptographic checksum generation requires processing the artifact content and therefore takes linear time relative to its size.

The project is designed as a small educational pipeline simulator rather than a production-scale build orchestration engine.

## 10. Security Considerations

A real CI/CD implementation should include:

- Secure storage of credentials and API tokens.
- Least-privilege deployment permissions.
- Dependency vulnerability scanning.
- Static Application Security Testing (SAST).
- Dynamic Application Security Testing (DAST).
- Software Composition Analysis (SCA).
- Signed build artifacts.
- Artifact checksum verification.
- Protected production branches.
- Deployment approval policies.
- Audit logging.
- Secrets management.
- Rollback procedures.
- Environment isolation.

The current implementations simulate security checks. They do not perform actual vulnerability scanning or production security enforcement.

The C++ standard hash function must not be used as a security checksum. Production implementations should use SHA-256 or a stronger approved cryptographic hash.

## 11. Important CI/CD Concepts

| Concept | Description |
|---|---|
| CI | Automated integration and validation of code changes |
| CD | Automated preparation and delivery of software |
| Pipeline | Ordered sequence of automated delivery stages |
| Build | Process of creating executable software or artifacts |
| Testing | Verification of application functionality and quality |
| Artifact | Packaged output produced by a build |
| Deployment | Releasing an artifact into an environment |
| Rollback | Returning to a previously working application version |
| Runner | System responsible for executing pipeline jobs |
| Workflow | Definition of automated development and delivery activities |

## 12. Real-World CI/CD Platforms

The concepts demonstrated here can be extended using:

- GitHub Actions
- GitLab CI/CD
- Jenkins
- Azure DevOps Pipelines
- CircleCI
- Buildkite
- Argo CD
- Tekton

A production implementation would connect repository events to pipeline triggers, use actual compilers and test frameworks, publish artifacts to a registry, and deploy applications through infrastructure automation.

## 13. Learning Outcomes

After completing this project, learners should understand:

1. The difference between Continuous Integration and Continuous Delivery.
2. How automated pipelines execute sequential stages.
3. How build artifacts are generated and validated.
4. How automated tests control deployment eligibility.
5. How pipeline failures are detected and recorded.
6. How deployment environments are managed.
7. How pipeline execution data can be stored in PostgreSQL.
8. How the same workflow can be implemented across multiple programming languages.
9. How CI/CD concepts connect to DevOps practices.
10. How educational pipeline simulations can be extended into real automation systems.

## 14. Future Extensions

Potential improvements include:

- Integrating GitHub repository webhooks.
- Adding GitLab CI/CD configuration.
- Running actual Python, Java, and C++ test suites.
- Implementing Docker image builds.
- Publishing artifacts to container registries.
- Adding Kubernetes deployment.
- Implementing production approval gates.
- Adding automated rollback.
- Integrating SonarQube.
- Adding dependency and container vulnerability scanning.
- Recording pipeline execution metrics.
- Implementing parallel test execution.

## 15. Final Project Scope

This project provides five independent implementations of a common CI/CD workflow.

It demonstrates the relationship between integration, building, testing, packaging, and deployment while introducing execution tracking, validation, error handling, and artifact management.

The implementations are educational simulations. They establish the foundation for building practical automated CI/CD pipelines using GitHub Actions, GitLab CI/CD, Jenkins, Docker, and Kubernetes.
