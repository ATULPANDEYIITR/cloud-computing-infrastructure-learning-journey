# Terraform Fundamentals: Providers, Resources, Variables, Outputs, and Execution Workflow

## 1. Introduction

Terraform is an infrastructure-as-code system used to define, provision, modify, and manage infrastructure through declarative configuration.

Instead of manually creating infrastructure through cloud-provider interfaces, engineers describe the desired infrastructure in configuration files. Terraform evaluates the configuration against its recorded state and determines which operations are necessary to reach the desired condition.

Terraform commonly uses HashiCorp Configuration Language (HCL).

A basic Terraform project contains:

| File | Purpose |
|---|---|
| `main.tf` | Provider and resource definitions |
| `providers.tf` | Provider configuration and version requirements |
| `variables.tf` | Input variable declarations |
| `terraform.tfvars` | Variable values |
| `outputs.tf` | Output declarations |
| `versions.tf` | Terraform and provider version constraints |

These files can be combined into a single `.tf` file. Terraform loads configuration files from the same working directory.

## 2. Terraform Architecture

The principal components are providers, resources, variables, outputs, configuration, state, and the Terraform execution engine.

### Provider

A provider is a plugin that enables Terraform to communicate with an external infrastructure platform or service.

Examples include:

- AWS
- Microsoft Azure
- Google Cloud
- Kubernetes
- GitHub
- Docker

Providers expose resource types and data sources that Terraform can use.

A provider configuration identifies the service connection and associated settings.

Provider version constraints help maintain consistent behavior between environments. The dependency lock file, `terraform.lock.hcl`, records selected provider versions and checksums.

Provider credentials should be supplied through secure authentication mechanisms rather than committed to source control.

### Resource

A resource represents an infrastructure object that Terraform manages.

Examples include:

- Virtual machines
- Storage buckets
- Virtual networks
- Databases
- Security groups
- DNS records

A resource declaration specifies its type, local configuration name, and arguments.

The complete resource address follows this structure:

`resource_type.resource_name`

For example:

`aws_instance.application`

The resource name is a Terraform configuration identifier. It is not necessarily the name assigned to the actual cloud resource.

Terraform compares resource configuration with its state and determines whether creation, modification, replacement, deletion, or no operation is necessary.

### Variables

Variables provide reusable inputs to Terraform configurations.

Common variable types include:

| Type | Description |
|---|---|
| `string` | Text value |
| `number` | Numeric value |
| `bool` | Boolean value |
| `list` | Ordered collection |
| `set` | Unique collection |
| `map` | Key-value collection |
| `object` | Structured collection |
| `tuple` | Ordered collection with defined element types |

Variable declarations can specify:

- Type constraints
- Default values
- Descriptions
- Validation conditions
- Sensitive-value indicators
- Null-value behavior

Variables can be supplied through command-line arguments, environment variables, variable definition files, and other supported input mechanisms.

A sensitive variable is masked in certain Terraform command outputs. The sensitive declaration does not encrypt its value or guarantee that it is absent from state.

Secrets require appropriate external storage, access controls, and encryption.

### Outputs

Outputs expose selected information from managed infrastructure.

Common examples include:

- Instance identifiers
- Public IP addresses
- Database endpoints
- Storage bucket names
- Network identifiers

Outputs can be referenced by other Terraform configurations through supported state or module interfaces.

An output can also be marked sensitive.

Outputs are useful for infrastructure integration, automation, and deployment reporting.

## 3. Terraform Configuration Relationships

The configuration components work together.

A simplified relationship is:

    Terraform Configuration
             |
             v
        Providers
             |
             v
          Resources
             |
             v
        Input Variables
             |
             v
       Resource Arguments
             |
             v
       Terraform Execution
             |
             v
       Infrastructure State
             |
             v
           Outputs

This relationship describes configuration and execution responsibilities. Variables and outputs are not sequential execution stages. They are configuration interfaces used throughout the workflow.

## 4. Terraform Execution Workflow

Terraform uses a defined command sequence to initialize dependencies, validate configuration, calculate changes, and manage infrastructure.

### Initialization: `terraform init`

Initialization prepares the working directory.

Its responsibilities include:

- Identifying required providers.
- Downloading provider plugins.
- Initializing configured modules.
- Configuring the backend.
- Creating or updating the provider dependency lock file.

Initialization does not normally create the infrastructure resources declared in the configuration.

The command should be executed whenever provider, module, or backend configuration changes require reinitialization.

### Validation: `terraform validate`

Validation checks whether the configuration is structurally valid.

It checks matters such as:

- HCL syntax
- Resource arguments
- Variable declarations
- Provider configuration structure
- Internal references
- Type compatibility

Validation does not establish whether a cloud account has sufficient permissions or whether an infrastructure operation will succeed.

It also does not replace infrastructure planning.

### Planning: `terraform plan`

Planning evaluates the configuration and compares the desired infrastructure with the current Terraform state and refreshed remote information.

Terraform produces an execution plan describing proposed changes.

Common plan operations include:

| Operation | Meaning |
|---|---|
| Create | Provision a new resource |
| Update | Modify an existing resource |
| Delete | Remove an existing resource |
| Replace | Destroy and recreate a resource |
| No-op | No infrastructure change required |

Planning is an important review stage because resource replacement and deletion can affect availability and data.

A saved plan can be created using `terraform plan -out=production.tfplan`.

A saved plan should be protected because it can contain sensitive configuration information.

### Applying: `terraform apply`

Applying executes the approved infrastructure operations.

Terraform uses dependency relationships to determine a valid execution order.

Some independent resources can be processed concurrently.

The apply operation updates Terraform state as infrastructure changes are completed.

An apply operation can fail because of:

- Invalid credentials
- Insufficient permissions
- API failures
- Quota restrictions
- Network problems
- Resource conflicts
- Invalid infrastructure arguments

A failed operation requires inspection of the Terraform output and state before another execution is attempted.

A saved plan can be applied using `terraform apply production.tfplan`.

When an exact saved plan is supplied, Terraform executes the operations represented by that plan rather than constructing an unrelated new plan.

### Outputs: `terraform output`

Outputs retrieve values exposed by the Terraform configuration.

The `-json` option provides structured output suitable for automation.

Sensitive outputs require particular care when retrieving or logging their values.

### Destruction: `terraform destroy`

Destruction removes infrastructure managed by the Terraform configuration and represented in its state.

This is a potentially destructive operation.

Production destruction should require explicit authorization, state protection, and an assessment of resource dependencies.

## 5. Terraform State Management

Terraform state is a critical part of infrastructure management.

It maps Terraform resource addresses to real infrastructure objects and stores information required to determine changes during future executions.

State provides information about:

- Managed resource identities
- Resource attributes
- Provider associations
- Dependency information
- Resource relationships
- Terraform-managed infrastructure

Terraform commonly uses local state during development and remote state backends in collaborative environments.

Remote state offers important operational capabilities:

- Centralized state storage
- Access control
- State locking where supported
- Encryption
- Backup and recovery
- Team collaboration

State must be treated as sensitive infrastructure data.

A state file can contain credentials, configuration values, and other sensitive information.

Terraform state should not be committed to an ordinary public source repository.

## 6. Variables and Outputs in a Practical Configuration

Consider an infrastructure deployment requiring a cloud region, an instance type, and an application instance.

The variable declarations define configurable values.

The provider uses the region variable to configure cloud access.

The resource consumes the instance type and other resource arguments.

The output exposes the resulting instance identifier.

This separates configuration inputs from resource implementation and infrastructure results.

The distinction is important:

- Variables supply values.
- Providers supply service integrations.
- Resources define managed infrastructure.
- Outputs expose selected results.
- State records managed infrastructure information.

## 7. Provider and Resource Dependencies

Terraform resources can depend on other resources.

Terraform normally detects dependencies through references.

For example, referencing a network identifier in a virtual machine configuration establishes a dependency.

Terraform constructs a dependency graph and determines a valid operation order.

The `depends_on` argument can express an explicit dependency when Terraform cannot infer one from ordinary references.

Unnecessary explicit dependencies should be avoided because they can reduce execution parallelism.

Resource dependencies affect creation, modification, and destruction ordering.

## 8. Implementation Details

The five source files provide different engineering perspectives on the same infrastructure concepts.

| File | Implementation perspective |
|---|---|
| Python | Configuration modeling and Terraform CLI orchestration |
| JavaScript | Event-driven infrastructure planning and workflow simulation |
| C++17 | Resource planning and infrastructure governance engine |
| Java 17 | Enterprise infrastructure and policy management |
| PostgreSQL | Relational execution metadata and governance reporting |

### Python implementation

The Python script defines:

- `TerraformConfiguration`
- `TerraformVariable`
- `VariableValidator`
- `Resource`
- `TerraformRunner`
- `TerraformWorkflow`
- `WorkflowStage`

The configuration model uses dictionaries and sets to organize providers, resources, variables, and outputs.

The variable validator checks names and supported types.

The Terraform runner executes the actual Terraform CLI through Python's subprocess interface.

It uses argument lists rather than shell command construction, checks execution return codes, enforces timeouts, and reports errors.

The workflow enforces initialization, validation, planning, application, and destruction transitions.

The script includes self-tests that exercise valid configurations, invalid provider references, and variable validation.

The default `test` operation does not provision infrastructure.

### JavaScript implementation

The JavaScript implementation emphasizes event-driven execution.

Its principal components are:

- `ProviderRegistry`
- `ResourceRegistry`
- `InfrastructurePlan`
- `InfrastructureWorkflow`
- `TerraformConfiguration`
- `Variable`

A `Map` maintains provider, resource, variable, and output registries.

A `Set`-based comparison is used to detect changes between planned and configured resource addresses.

The `EventEmitter` publishes workflow events.

Promises demonstrate asynchronous execution boundaries.

The planning engine compares current infrastructure state with the desired resource configuration.

It identifies creation, modification, deletion, and unchanged resources.

The implementation is an in-memory simulation, not an alternative Terraform provider or infrastructure API client.

### C++17 implementation

The C++ program focuses on domain modeling, resource comparison, and policy evaluation.

Its primary components include:

- `ProviderRegistry`
- `ResourceRegistry`
- `InfrastructurePlanner`
- `GovernanceEngine`
- `RepositoryWorkflow`
- `VariableValidator`

STL maps maintain resource addresses and infrastructure attributes.

The planner compares existing and desired resource definitions.

The governance engine evaluates protected-branch conditions, approvals, status checks, unresolved discussions, draft status, and merge conflicts.

This demonstrates an important operational relationship: infrastructure changes can be reviewed and governed through a source-control workflow before execution.

The C++ implementation uses standard-library components and does not require external packages.

### Java 17 implementation

The Java implementation models an enterprise infrastructure management system.

It uses records for immutable domain objects.

Important domain types include:

- `Provider`
- `Variable`
- `Resource`
- `Output`
- `Plan`
- `Review`
- `BranchProtectionPolicy`
- `MergeRequest`
- `EligibilityResult`

The `ProviderRegistry` manages provider definitions.

The `InfrastructureCatalog` manages resource declarations.

The `PlanService` determines required infrastructure operations.

The `WorkflowService` enforces execution transitions.

The `GovernanceService` evaluates whether a proposed change satisfies the repository policy.

Eligible approvals are counted using distinct reviewer identities. Ineligible reviewers do not contribute to the approval threshold.

The implementation also distinguishes a failed required status check from an approval failure.

## 9. PostgreSQL Data Model

The PostgreSQL implementation provides relational storage for infrastructure configuration and execution metadata.

The principal relationships are:

    Users
      |
      v
    Projects
      |
      +---- Providers
      |
      +---- Variables
      |
      +---- Resources
      |
      +---- Outputs
      |
      +---- Terraform Runs
                 |
                 +---- Plan Actions
                 |
                 +---- Status Checks
                 |
                 +---- Run Approvals
                 |
                 +---- State Snapshots
                 |
                 +---- Audit Events

Repository governance is represented separately:

    Repositories
        |
        +---- Branches
        |
        +---- Pull Requests
        |         |
        |         +---- Reviews
        |         |
        |         +---- Review Comments
        |
        +---- Branch Protection Policies
                  |
                  +---- Required Status Checks

### Relational integrity

Primary keys identify individual records.

Foreign keys maintain relationships between projects, providers, resources, users, runs, and approvals.

Unique constraints prevent duplicate provider versions, resource addresses, and variable names within a project.

Check constraints enforce valid values and prevent invalid data combinations.

Indexes support common retrieval operations, including execution history, resource status, and audit reporting.

A GIN index supports JSONB attribute searches.

### Execution tracking

The `terraform_runs` table records individual infrastructure operations.

Each run records:

- Project
- Initiating user
- Action
- Workspace
- Terraform version
- Configuration hash
- Execution status
- Start time
- Completion time
- Failure information

The execution transition trigger prevents invalid state changes and modification of terminal run statuses.

### Plan actions

The `terraform_plan_actions` table records proposed infrastructure operations.

Each row represents an operation associated with a resource address.

The `before_attributes` and `after_attributes` fields allow the database to record differences between existing and desired configuration.

This table provides historical execution metadata. It does not independently calculate Terraform plans.

### Approval management

The `run_approvals` table records approval decisions for infrastructure operations.

The approval evaluation function counts distinct active administrators and reviewers.

The sample policy requires:

| Environment | Required approvals |
|---|---:|
| Development | 0 |
| Staging | 1 |
| Production | 2 |

Approval records represent authorization decisions. They are distinct from automated validation and security checks.

### Status checks

The `status_check_results` table records automated execution results.

Possible states include:

- Pending
- Passed
- Failed
- Skipped

The status evaluation function verifies that all required checks have passed.

A missing required check is not treated as successful.

### Branch protection

The branch protection table stores repository-level controls.

These include:

- Required approvals
- Required status checks
- Resolved conversation requirements
- Linear-history requirements
- Direct-push restrictions
- Force-push restrictions
- Branch deletion restrictions
- Administrator bypass configuration

Branch protection controls repository operations. It does not directly provision infrastructure.

### State snapshots

The state snapshot table records state hashes, serial numbers, resource counts, and execution references.

It deliberately avoids storing complete Terraform state documents.

Native Terraform state remains the responsibility of a protected Terraform backend.

## 10. Important Technical Distinctions

Several concepts operate at different layers and must not be treated as interchangeable.

| Concept | Responsibility |
|---|---|
| Provider | Connects Terraform to an external service |
| Resource | Defines an infrastructure object |
| Variable | Supplies configuration input |
| Output | Exposes selected configuration results |
| Plan | Describes proposed infrastructure changes |
| State | Records Terraform-managed infrastructure |
| Apply | Executes planned infrastructure operations |
| Repository review | Evaluates proposed source changes |
| Approval | Records a review or execution authorization decision |
| Branch protection | Enforces repository-level conditions |

A successful configuration validation does not establish that infrastructure can be provisioned.

A successful plan does not establish that an apply operation will succeed.

An approval does not replace status checks.

A successful status check does not automatically authorize an infrastructure operation.

A successful infrastructure operation does not eliminate the need for state management and operational monitoring.

## 11. Security and Failure Management

Infrastructure automation requires security controls throughout the execution lifecycle.

### Credential protection

- Avoid hardcoding cloud credentials.
- Use environment-based or workload-based authentication.
- Use external secret managers.
- Restrict access to sensitive variable values.
- Avoid printing sensitive outputs.
- Protect Terraform state and saved plans.

### Provider management

- Specify appropriate provider version constraints.
- Commit `terraform.lock.hcl`.
- Review provider upgrades.
- Use trusted provider sources.
- Restrict provider permissions.

### Infrastructure protection

- Review destructive plan operations.
- Apply least-privilege permissions.
- Protect production workspaces.
- Use remote state locking where supported.
- Maintain state backups.
- Monitor infrastructure drift.

### Failure conditions

| Failure | Appropriate response |
|---|---|
| Provider initialization failure | Inspect provider source, version, and connectivity |
| Invalid configuration | Correct HCL and repeat validation |
| Missing variable | Supply a valid value or default |
| Authentication failure | Verify identity and permissions |
| Planning failure | Inspect provider responses and resource dependencies |
| Apply failure | Inspect partial infrastructure changes and state |
| State-lock conflict | Verify the active operation before recovering the lock |
| Resource replacement | Review data-loss and service-availability implications |
| Failed security check | Block the governed execution |
| Insufficient approval | Obtain authorization from eligible reviewers |

State-lock recovery should never be performed simply to bypass another active infrastructure operation.

## 12. Performance Considerations

Terraform performance depends on resource count, provider behavior, dependency relationships, backend latency, and API rate limits.

Important considerations include:

- Avoid unnecessary resource dependencies.
- Use appropriate provider parallelism.
- Separate environments into suitable state boundaries.
- Avoid excessively large configurations.
- Use data sources when existing infrastructure must be queried.
- Review state size and resource refresh performance.
- Avoid unnecessary repeated provider initialization.
- Use indexes for frequently queried execution metadata.

The Python and JavaScript implementations use dictionary- or map-based resource lookup, providing approximately constant-time average lookup.

The C++ planner uses ordered maps, giving logarithmic lookup complexity.

The PostgreSQL implementation uses indexes and relational constraints to support execution reporting and governance queries.

## 13. Practical Execution Sequence

A controlled infrastructure workflow follows this sequence:

| Stage | Operation | Expected result |
|---|---|---|
| 1 | Define providers | Service integration configured |
| 2 | Define variables | Reusable inputs declared |
| 3 | Define resources | Desired infrastructure described |
| 4 | Define outputs | Required values exposed |
| 5 | Initialize | Providers and modules prepared |
| 6 | Validate | Configuration structure checked |
| 7 | Plan | Proposed changes calculated |
| 8 | Review | Infrastructure modifications examined |
| 9 | Approve | Required authorization obtained |
| 10 | Apply | Infrastructure operations executed |
| 11 | Verify | State and infrastructure examined |
| 12 | Monitor | Operational changes observed |

The workflow should be performed separately for development, staging, and production environments, with stronger authorization and change controls for production.

## 14. Implementation Limitations

The implementations have deliberately different scopes.

- Python executes real Terraform CLI commands against an existing configuration directory.
- JavaScript simulates configuration and state changes in memory.
- C++17 implements a local infrastructure planning and repository governance model.
- Java 17 implements an enterprise-oriented domain and policy model.
- PostgreSQL stores execution metadata and evaluates selected governance conditions.

The JavaScript, C++, and Java implementations do not communicate with cloud-provider APIs.

The PostgreSQL database is not a Terraform backend and does not replace Terraform's state engine, dependency graph, provider plugins, or execution engine.

The governance examples are simplified policy models. Actual repository and infrastructure enforcement must also be configured in the relevant source-control platform, deployment system, and cloud environment.
