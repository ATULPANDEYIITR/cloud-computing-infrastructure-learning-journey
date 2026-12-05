# Infrastructure as Code Fundamentals

## 1. Introduction

Infrastructure as Code (IaC) is an engineering approach in which infrastructure resources and their configuration are described in machine-readable files rather than managed exclusively through manual operations.

Infrastructure may include:

- Virtual networks and subnets
- Virtual machines and compute instances
- Databases
- Storage services
- Firewalls and security rules
- Load balancers
- Identity and access configurations
- Monitoring and logging services

An infrastructure configuration describes the intended environment. An execution system compares that configuration with the existing environment and determines which operations are necessary.

The implementations in this project demonstrate infrastructure specification, validation, planning, execution, state management, version control, drift detection, and governance.

## 2. Declarative and Imperative Infrastructure Models

### Declarative model

A declarative model describes the required final state of infrastructure.

For example, a server specification may define:

- Four virtual CPUs
- Sixteen gigabytes of memory
- A specified network
- A designated geographic region

The configuration describes the required result rather than every individual operation needed to produce it.

The infrastructure engine determines whether the server must be created, updated, or left unchanged.

### Imperative model

An imperative model describes the operations to execute.

A server provisioning workflow may involve:

1. Creating a virtual network.
2. Allocating a subnet.
3. Creating a virtual machine.
4. Attaching the machine to the network.
5. Applying security settings.
6. Verifying the resulting configuration.

The order and success of these operations determine the resulting infrastructure.

### Comparison

| Characteristic | Declarative | Imperative |
|---|---|---|
| Primary concern | Desired state | Execution procedure |
| Description | Required outcome | Required operations |
| Execution order | Determined by the engine | Defined by the workflow |
| State comparison | Central mechanism | Depends on implementation |
| Drift correction | Supported through reconciliation | Requires explicit handling |
| Repeated execution | Can be idempotent | Must be designed for idempotency |
| Typical use | Infrastructure specifications | Provisioning and orchestration |

These approaches are complementary. Declarative specifications define what should exist, while imperative operations perform the required changes.

## 3. Infrastructure State

Infrastructure management requires distinguishing between three states.

### Desired state

The desired state is the infrastructure described by the current configuration.

It represents the intended resource inventory and its properties.

### Actual state

The actual state represents the infrastructure currently observed from the provider.

It may differ from the configuration because of manual modifications, failed operations, external automation, or incomplete provisioning.

### Recorded state

Recorded state contains information maintained by the infrastructure management system.

It can include resource identifiers, provider references, previous configuration information, and relationships between managed resources.

Recorded state is not automatically equivalent to actual infrastructure state. A reliable system must verify the provider's current state rather than assuming that its stored records are always accurate.

### State reconciliation

The basic reconciliation process is:

    Configuration
          |
          v
    Desired State
          |
          v
    Compare with Actual State
          |
          v
      Change Plan
          |
          v
    Policy Validation
          |
          v
       Approval
          |
          v
       Execution
          |
          v
    Updated Infrastructure
          |
          v
      Verification

The Python, JavaScript, C++, and Java implementations use this general workflow.

## 4. Resource Modeling

A resource represents an individually managed infrastructure object.

Each resource has:

| Attribute | Meaning |
|---|---|
| Resource ID | Unique logical identifier |
| Resource type | Network, server, database, or storage |
| Properties | Resource-specific configuration |
| Dependencies | Other resources required for operation |
| Actual state | Observed provider configuration |

The example environment contains four resources.

| Resource | Type | Configuration |
|---|---|---|
| main-network | Network | 10.0.0.0/16 |
| application-server | Server | 4 CPUs, 16 GB memory |
| application-database | Database | PostgreSQL 18 |
| application-storage | Storage | 500 GB, encryption enabled |

The application server depends on the network.

This relationship matters because the server must not be provisioned before its required network exists.

Resource dependencies form a directed graph. A production implementation should validate this graph for missing dependencies and cycles before execution.

A topological ordering can determine a valid provisioning sequence.

## 5. Infrastructure Change Planning

A change plan represents the difference between desired and actual infrastructure.

Four operations are modeled.

| Operation | Condition | Meaning |
|---|---|---|
| CREATE | Resource does not exist | Provision a new resource |
| UPDATE | Resource properties differ | Modify an existing resource |
| DELETE | Resource is absent from desired configuration | Remove or decommission an existing resource |
| NO_CHANGE | Resource already matches | No operation required |

The basic reconciliation function is:

    Plan = Desired State - Actual State

This expression represents a comparison rather than ordinary numerical subtraction.

A planning engine must inspect resource identifiers, resource types, and relevant properties.

### Idempotency

An operation is idempotent when repeating it produces the same intended result without introducing additional unintended changes.

For infrastructure management, repeated application of an unchanged configuration should normally produce no additional changes.

For example:

- First execution creates four resources.
- Second execution identifies four unchanged resources.
- Third execution identifies the same four unchanged resources.

Idempotency reduces unnecessary provider operations and improves operational reliability.

## 6. Infrastructure Drift

Infrastructure drift occurs when actual infrastructure differs from the intended configuration.

Common causes include:

- Manual changes through cloud management consoles
- Emergency operational modifications
- External automation
- Configuration changes outside the managed repository
- Incomplete provisioning
- Incorrect state recovery

Consider a server whose desired CPU allocation is four.

An administrator manually changes its allocation to eight.

The actual infrastructure now differs from the desired configuration.

A reconciliation engine detects the difference and proposes an update.

The Python, JavaScript, C++, and Java programs explicitly simulate this scenario.

Drift detection should distinguish between missing resources, unexpected resources, resource-type differences, and property differences.

Not every detected difference should automatically be corrected. Some changes may require investigation or an explicit exception.

## 7. Reproducibility

Reproducibility means that the same validated infrastructure configuration, execution inputs, provider capabilities, and relevant external conditions can produce a consistent infrastructure result.

A reproducible workflow requires:

- Versioned configuration files
- Explicit resource properties
- Controlled environment-specific values
- Validated dependencies
- Consistent execution procedures
- Provider and module version information
- Controlled access to secrets
- Recorded execution results

### Environment separation

Development, staging, and production environments should have distinct configurations or controlled environment-specific inputs.

For example:

| Property | Development | Production |
|---|---|---|
| Server size | Small | Larger |
| Database access | Private | Private |
| Storage encryption | Required | Required |
| Approval | Standard | Stronger |
| Deployment controls | Basic | Restricted |

Environment differences should be explicit rather than introduced through undocumented manual modifications.

### Reproducibility limitations

Identical configuration files do not guarantee identical infrastructure in every situation.

Differences can arise from:

- Provider service changes
- Region availability
- Resource quotas
- External dependencies
- Mutable software images
- Randomly allocated identifiers
- Uncontrolled secrets
- Provider API behavior

Reliable reproducibility therefore requires control over both configuration and relevant execution dependencies.

## 8. Version Control for Infrastructure

Infrastructure configuration should be maintained in a version-controlled repository.

Version control provides a record of configuration changes and supports collaboration, review, and recovery.

A typical workflow is:

    main
      |
      +-- feature/network-configuration
      |
      +-- feature/database-security
      |
      +-- feature/server-capacity
      |
      v
    Review Changes
      |
      v
    Validate Configuration
      |
      v
    Approve Changes
      |
      v
    Merge into Main
      |
      v
    Generate Infrastructure Plan
      |
      v
    Approve Execution
      |
      v
    Apply Infrastructure Changes

### Important version-control practices

1. Store infrastructure configuration in Git.
2. Use meaningful commit messages.
3. Review changes before merging.
4. Validate configurations before execution.
5. Protect production configuration branches.
6. Maintain versioned deployment records.
7. Preserve the relationship between configurations and commits.
8. Use tags or immutable releases for deployment identification.

### Configuration versions

The implementations use semantic version identifiers such as:

- 1.0.0
- 1.1.0
- 2.0.0

A configuration version identifies a particular specification release.

It should be associated with the relevant repository commit and a cryptographic configuration hash.

A hash can help detect accidental changes to stored configuration data. It does not establish the authenticity of a configuration unless the hash itself is protected by a trusted mechanism.

## 9. Python Implementation

The Python program implements a complete infrastructure simulation using standard-library features.

### Main components

| Component | Responsibility |
|---|---|
| Resource | Represents an infrastructure resource |
| InfrastructureConfig | Stores desired configuration |
| InfrastructureProvider | Simulates actual infrastructure |
| PlanningEngine | Compares desired and actual state |
| ApplyEngine | Executes planned operations |
| ConfigurationRepository | Stores versioned configuration |
| StateManager | Persists infrastructure state |

### Planning algorithm

The planning engine uses dictionaries keyed by resource identifiers.

This allows efficient resource lookup.

For each desired resource:

- Missing resource produces CREATE.
- Different properties produce UPDATE.
- Matching properties produce NO_CHANGE.

The engine then identifies actual resources missing from the desired specification and produces DELETE operations.

With hash-based dictionaries, the comparison has approximately O(n + m) expected time complexity for n desired resources and m actual resources, excluding property comparison costs.

### Configuration persistence

The configuration repository stores JSON files with environment and version identifiers.

Existing versions cannot be overwritten.

The state manager uses a temporary file followed by an atomic replacement operation.

This reduces the possibility of leaving partially written state files.

### Failure handling

The provider maintains a snapshot before execution.

If an operation fails, the simulator restores the previous snapshot.

This represents simplified transactional behavior. A real cloud provider may not support atomic rollback across independent resources. Production recovery may require compensating operations and reconciliation.

## 10. JavaScript Implementation

The JavaScript implementation emphasizes asynchronous execution and event-driven infrastructure management.

### Main components

| Component | Responsibility |
|---|---|
| InfrastructureConfiguration | Validates desired state |
| InfrastructurePolicy | Evaluates configuration rules |
| InfrastructureProvider | Maintains simulated resources |
| Planner | Generates infrastructure changes |
| ApplyService | Executes operations asynchronously |
| ConfigurationStore | Persists versioned configurations |

### Event-driven behavior

The provider extends Node.js EventEmitter.

It emits events when:

- Resources change.
- Infrastructure drift is detected.

Event consumers can use these notifications to update monitoring systems, audit records, or operational dashboards.

### Asynchronous execution

The provider uses asynchronous operations to simulate communication with infrastructure APIs.

The apply service awaits each operation.

This provides deterministic sequential execution in the example.

Real infrastructure systems may use bounded concurrency for independent resources while preserving dependency ordering.

### Configuration integrity

The configuration store calculates SHA-256 hashes.

The stored hash is checked when configuration data is loaded.

The implementation also restricts configuration filenames to the designated storage directory.

This prevents simple path traversal through externally supplied filenames.

## 11. C++17 Implementation

The C++ program focuses on infrastructure state management and a governance-oriented execution engine.

### Main components

| Component | Responsibility |
|---|---|
| Resource | Represents typed infrastructure resources |
| Configuration | Validates desired infrastructure |
| InfrastructureState | Maintains actual infrastructure |
| PlanningEngine | Calculates required operations |
| GovernancePolicy | Evaluates execution authorization |
| ApplyEngine | Executes changes and handles failures |

### Design decisions

The implementation uses:

- Structures for resource and change records
- Enumerations for resource types and operations
- Maps for deterministic resource lookup
- Sets for identifier uniqueness
- STL algorithms for searching and ordering
- Exceptions for invalid operations

The state engine uses ordered maps, providing deterministic traversal and O(log n) lookup, insertion, and deletion.

This is useful when predictable ordering is important.

### Failure recovery

The engine copies the initial infrastructure state before execution.

If an operation fails, the original state is restored.

This is a simulation of rollback rather than a guarantee that real external infrastructure can be restored atomically.

## 12. Java 17 Implementation

The Java program models infrastructure management as an enterprise service.

### Main components

| Component | Responsibility |
|---|---|
| Resource record | Immutable resource definition |
| InfrastructureConfiguration | Configuration validation |
| GovernanceRule | Policy evaluation contract |
| GovernancePolicy | Aggregates governance rules |
| ApprovalService | Verifies reviewer authorization |
| InfrastructureProvider | Simulates infrastructure operations |
| PlanningService | Calculates resource changes |
| InfrastructureService | Controls execution and audit records |

### Immutable domain objects

Java records provide concise domain models.

Resource properties are copied into immutable maps.

Configuration resource lists are copied into immutable lists.

This prevents accidental modification of the original desired configuration during execution.

### Governance and approvals

The approval service verifies that reviewers are authorized.

It counts distinct eligible reviewers rather than counting repeated approval records from the same person.

The governance policy specifies the required number of approvals and deletion approval requirements.

### Audit records

Each execution produces an audit record containing:

- Run identifier
- Configuration version
- Execution timestamp
- Execution status
- Change count
- Execution result

This separates operational history from the current infrastructure state.

## 13. PostgreSQL Implementation

The PostgreSQL implementation models an infrastructure management system as a relational database.

### Database entities

| Table | Purpose |
|---|---|
| organizations | Organization records |
| users | User identities |
| user_roles | User authorization roles |
| repositories | Infrastructure repositories |
| configurations | Immutable configuration versions |
| configuration_resources | Desired resource specifications |
| infrastructure_resources | Actual infrastructure state |
| resource_dependencies | Resource dependency relationships |
| infrastructure_runs | Execution records |
| infrastructure_changes | Planned operations |
| approval_requests | Execution approvals |
| governance_policies | Environment-specific controls |
| infrastructure_audit | Audit history |

### Relational structure

    Organization
        |
        +-- Users
        |     |
        |     +-- User Roles
        |
        +-- Repositories
                |
                +-- Configurations
                |       |
                |       +-- Configuration Resources
                |       |
                |       +-- Infrastructure Runs
                |               |
                |               +-- Infrastructure Changes
                |               |
                |               +-- Approval Requests
                |
                +-- Infrastructure Resources
                |
                +-- Governance Policies

### Integrity controls

The schema uses primary keys, foreign keys, unique constraints, check constraints, and indexes.

The configuration validation trigger enforces selected resource-specific conditions.

The immutable configuration trigger prevents changes to published configuration versions.

The execution transition trigger restricts invalid run-state transitions.

### Planning function

The `generate_infrastructure_plan` function compares configuration resources against actual infrastructure.

It records:

- New resources
- Modified resources
- Unchanged resources
- Resources absent from the desired specification

The resulting operations are stored in `infrastructure_changes`.

### Eligibility view

The `infrastructure_run_eligibility` view evaluates whether an infrastructure run satisfies its approval and deletion requirements.

The view distinguishes execution eligibility from the existence of a configuration.

A valid configuration is not automatically authorized for execution.

### Execution procedure

The `apply_infrastructure_run` procedure:

1. Locks the infrastructure run.
2. Checks its execution state.
3. Checks governance eligibility.
4. Validates the executing user.
5. Changes the run status.
6. Processes planned operations.
7. Updates actual resource records.
8. Creates an audit record.

The procedure executes inside a PostgreSQL transaction.

A raised exception causes the surrounding transaction to roll back when the caller allows the error to propagate.

The database implementation simulates resource provisioning by updating relational state. It does not call an actual cloud provider.

## 14. Security Considerations

Infrastructure configuration can affect systems that store sensitive information or provide critical services.

Security controls should be integrated into the configuration lifecycle.

### Identity and access management

Use role-based access control.

Separate responsibilities for:

- Configuration development
- Infrastructure execution
- Security approval
- Repository administration
- Audit access

A developer should not automatically receive unrestricted production execution privileges.

### Secret management

Passwords, private keys, API tokens, and database credentials should not be stored directly in ordinary configuration files.

Use controlled secret-management systems and restrict access to authorized execution identities.

### Network security

Databases and storage resources should use private access unless an explicitly reviewed requirement justifies otherwise.

Network rules should follow least-privilege principles.

### Storage security

Encryption should be enabled for sensitive data.

Access policies should be restrictive.

Storage configurations should avoid unintended public exposure.

### Execution security

Before applying infrastructure changes:

- Validate the configuration.
- Review destructive operations.
- Verify the execution identity.
- Check approvals.
- Confirm the target environment.
- Record execution results.

A production execution process should also implement concurrency controls, state locking, backup procedures, and recovery testing.

## 15. Performance and Reliability

Infrastructure systems may manage thousands of resources across multiple environments.

Important engineering considerations include:

| Area | Consideration |
|---|---|
| Resource lookup | Use indexed identifiers |
| State comparison | Avoid unnecessary provider requests |
| Dependency ordering | Use graph-based ordering |
| Concurrency | Bound parallel operations |
| Provider requests | Apply retry and timeout policies |
| Execution | Separate planning from application |
| State storage | Protect against concurrent writers |
| Auditing | Maintain searchable execution records |
| Drift detection | Use scheduled and event-driven reconciliation |

### State locking

Two independent execution processes should not modify the same infrastructure state concurrently without coordination.

State locking or equivalent distributed coordination prevents conflicting operations.

### Retry handling

Transient network errors may justify retries.

Retries should use bounded attempts and exponential backoff.

Non-retryable validation and authorization failures should not be repeatedly submitted.

### Partial failure

Real infrastructure operations are not generally atomic across multiple provider resources.

If a deployment creates three resources and fails on the fourth, the first three may remain.

Recovery therefore requires resource inspection, compensating operations, and another reconciliation plan.

## 16. Limitations of the Implementations

The five source implementations are educational infrastructure-management simulations.

They do not provision actual cloud resources.

| Capability | Implemented behavior | Production requirement |
|---|---|---|
| Configuration | JSON or typed objects | Validated configuration formats |
| Planning | Desired/actual comparison | Provider-aware planning |
| Execution | Simulated resource operations | Authenticated provider APIs |
| State | In-memory or local persistence | Secure remote state |
| Drift | Simulated external changes | Provider refresh operations |
| Approval | Local authorization rules | Enterprise identity integration |
| Version control | Version identifiers and hashes | Git repository integration |
| Rollback | Local snapshot restoration | Compensating infrastructure operations |
| Security | Basic policy checks | Comprehensive policy enforcement |
| Monitoring | Console output and audit records | Centralized observability |

The SQL implementation provides relational persistence and transactional workflow management, but its infrastructure execution procedure changes database records rather than provisioning external resources.

The examples also use simplified resource properties. Production configurations require provider-specific validation, lifecycle rules, immutable resource handling, dependency graphs, and sensitive-data controls.

## 17. Key Terminology

| Term | Definition |
|---|---|
| Infrastructure as Code | Managing infrastructure through machine-readable configuration and automated processes |
| Declarative configuration | Description of the intended infrastructure state |
| Imperative execution | Explicit sequence of operations |
| Desired state | Intended resource configuration |
| Actual state | Observed infrastructure configuration |
| Recorded state | Information maintained by the infrastructure management system |
| Reconciliation | Process of comparing and correcting infrastructure state |
| Idempotency | Repeated execution produces no unintended additional changes |
| Infrastructure drift | Difference between intended and actual infrastructure |
| Provisioning | Creation and configuration of infrastructure resources |
| Dependency graph | Representation of relationships between resources |
| Configuration version | Identifier for a particular infrastructure specification |
| Change plan | Description of proposed infrastructure operations |
| State locking | Mechanism preventing conflicting concurrent state operations |
| Rollback | Recovery toward an earlier state after failure |
| Policy enforcement | Application of mandatory infrastructure rules |
| Reproducibility | Ability to recreate a consistent infrastructure configuration |

## 18. Fundamental Engineering Distinctions

The central distinctions in infrastructure management are:

1. Declarative configuration describes the required outcome.
2. Imperative execution performs the operations needed to achieve that outcome.
3. Desired state represents the intended infrastructure.
4. Actual state represents what currently exists.
5. Recorded state supports resource tracking but must not be blindly trusted.
6. Reconciliation identifies and corrects differences.
7. Version control preserves the history of infrastructure specifications.
8. Governance determines whether proposed operations are permitted.
9. Approval establishes authorization for controlled execution.
10. Reproducibility depends on configuration, execution dependencies, provider behavior, and controlled external inputs.

These mechanisms work together to make infrastructure changes traceable, repeatable, reviewable, and operationally controlled.
