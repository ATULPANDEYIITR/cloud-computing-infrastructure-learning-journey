# Advanced Terraform: Dependencies, Workspaces, Lifecycle Rules, Provisioners and Dynamic Blocks

## 1. Terraform Architecture

Terraform is a declarative infrastructure-as-code system. Infrastructure is described through configuration files, compared with the recorded state, converted into an execution plan, and applied through provider APIs.

The central distinction is between desired configuration and actual infrastructure state.

- **Configuration:** Describes the infrastructure that should exist.
- **State:** Records Terraform's understanding of managed infrastructure and its provider resource identities.
- **Plan:** Describes the proposed changes required to reconcile configuration and state.
- **Apply:** Executes the approved operations.
- **Provider:** Implements the interface through which Terraform communicates with an infrastructure platform.
- **Workspace:** Provides a separate state instance for a configuration.

The implementations in this project simulate these mechanisms using independent domain models.

## 2. Dependency Management

### 2.1 Resource dependencies

Infrastructure resources frequently depend on other resources.

Example:

A virtual machine requires a subnet. The subnet requires a virtual network. Terraform must respect these relationships during execution.

The dependency graph is:

    Virtual Network
          |
          v
        Subnet
          |
          v
      Application
          |
          v
      Deployment

Terraform recognizes dependencies through references between resource attributes. Explicit dependencies can be declared with `depends_on` when the relationship cannot be inferred from an expression.

### 2.2 Implicit dependencies

An expression referencing another resource creates an implicit dependency.

For example, using a network resource's identifier in a subnet configuration establishes the required ordering.

Implicit dependencies are generally preferable because they express the actual data relationship.

### 2.3 Explicit dependencies

The `depends_on` meta-argument declares a dependency that might not be visible through direct attribute references.

It is useful when an operation requires another resource to complete even though no output attribute is consumed.

Excessive explicit dependencies can reduce parallel execution and make infrastructure graphs harder to maintain.

### 2.4 Dependency graph algorithm

The Python, C++17 and Java implementations use topological sorting.

The algorithm:

1. Calculates the incoming dependency count for each resource.
2. Identifies resources without dependencies.
3. Processes those resources.
4. Reduces the dependency count of their dependent resources.
5. Continues until all resources have been processed.

A resource cannot be executed while its dependencies remain incomplete.

A cycle makes a valid execution order impossible.

For a graph containing \(V\) resources and \(E\) dependency edges, topological sorting has a time complexity of:

\[
O(V+E)
\]

The implementations reject missing resources and dependency cycles before applying changes.

### 2.5 Parallel execution

Independent resources can be created concurrently.

For example:

    Network
       |
       v
     Subnet
      /  \
     v    v
    VM   Database

The VM and database can be processed concurrently after the subnet is ready.

The JavaScript implementation uses asynchronous operations and bounded concurrency. Dependency waves prevent a dependent resource from starting prematurely.

Terraform itself determines parallel execution from its dependency graph and configured parallelism.

## 3. Terraform Workspaces

### 3.1 Definition

A Terraform workspace is an independent state instance associated with a Terraform configuration.

Named workspaces can separate infrastructure state for environments such as:

- Development
- Testing
- Staging
- Production

The configuration can remain shared while the workspace state differs.

### 3.2 Workspace isolation

Consider:

| Attribute | Development | Production |
|---|---|---|
| Workspace | development | production |
| Network CIDR | 10.0.0.0/16 | 10.10.0.0/16 |
| Instance type | t3.small | t3.large |
| State | Independent | Independent |
| Revision | Independent | Independent |

The Python, JavaScript, C++17 and Java implementations maintain separate workspace collections.

Selecting a workspace changes the state context used by subsequent operations.

Resources in one workspace cannot be used as direct dependencies of resources in another workspace.

### 3.3 State isolation is not complete security isolation

Terraform workspaces do not automatically provide:

- Separate cloud accounts.
- Independent IAM permissions.
- Separate credentials.
- Independent provider authorization.
- Strong organizational access boundaries.

For production environments, separate credentials, backend permissions, state access controls and account boundaries may be necessary.

### 3.4 Remote state and locking

A production Terraform backend should provide:

- Remote state storage.
- Encryption at rest.
- Access control.
- State locking.
- State versioning.
- Recovery capabilities.

State locking prevents simultaneous operations from modifying the same state without coordination.

The Python and JavaScript implementations simulate state persistence and operation locking. PostgreSQL demonstrates conditional workspace locking.

These simulations are not substitutes for Terraform's actual backend locking mechanisms.

## 4. Lifecycle Rules

Terraform lifecycle meta-arguments control how resource changes are handled.

The primary lifecycle mechanisms are:

| Rule | Purpose |
|---|---|
| `create_before_destroy` | Creates a replacement before destroying the existing resource when supported |
| `prevent_destroy` | Rejects planned destruction while the rule remains in configuration |
| `ignore_changes` | Excludes selected attributes from update consideration |
| `replace_triggered_by` | Triggers replacement when specified resources or attributes change |

### 4.1 create_before_destroy

This rule changes replacement ordering.

Without it:

    Destroy Existing Resource
              |
              v
      Create Replacement

With it:

    Create Replacement
              |
              v
      Verify Replacement
              |
              v
    Destroy Existing Resource

This can reduce service interruption.

It is not a universal zero-downtime guarantee. Infrastructure providers may impose naming restrictions, quotas, uniqueness constraints or dependency limitations.

### 4.2 prevent_destroy

This rule protects important infrastructure against accidental destruction.

Examples include:

- Production databases.
- Critical network infrastructure.
- Persistent storage.
- Important encryption resources.

When Terraform plans a destructive operation against a resource with `prevent_destroy`, it rejects the operation while the lifecycle rule remains configured.

Removing the resource configuration also removes its lifecycle protection from the configuration. Therefore, this rule must not be treated as a permanent deletion safeguard.

External backups, access restrictions and organizational policies remain necessary.

### 4.3 ignore_changes

Some infrastructure attributes are modified outside Terraform.

For example, an external monitoring service may modify an instance attribute.

The `ignore_changes` rule prevents selected differences from triggering routine reconciliation.

It should be applied narrowly. Excessive use can conceal configuration drift and reduce visibility into the actual infrastructure state.

### 4.4 replace_triggered_by

Some changes require replacement rather than an ordinary update.

For example, changing an AMI identifier can require a new compute instance.

The rule allows another resource or attribute change to trigger replacement.

It expresses a replacement dependency rather than a general dependency-ordering rule.

### 4.5 Lifecycle evaluation

The implementations compare existing and desired attributes.

The evaluation process is:

    Existing Configuration
             |
             v
    Compare Desired Values
             |
             v
    Identify Changed Attributes
             |
             v
      Apply ignore_changes
             |
             v
      Check Replacement Rules
             |
             v
       Select Operation
        /     |      \
       v      v       v
     No-op  Update  Replace

The Python and C++17 versions use explicit action classification. JavaScript uses a dedicated lifecycle policy evaluator, while Java uses an immutable lifecycle policy record.

The PostgreSQL implementation stores lifecycle policies independently from resource configuration.

## 5. Provisioners

### 5.1 Definition

Provisioners execute commands or scripts associated with resource creation or destruction.

Terraform supports:

- `local-exec`
- `remote-exec`
- `file`

Provisioners are intended for exceptional situations where provider-native functionality or configuration-management mechanisms are insufficient.

They should not be the default method for configuring infrastructure.

### 5.2 Creation-time provisioners

A creation-time provisioner executes after the associated resource has been created.

Typical use cases include:

- Bootstrap operations.
- External registration.
- Initial configuration.
- One-time integration operations.

### 5.3 Destruction-time provisioners

A destruction-time provisioner can execute before the associated resource is destroyed.

It may support cleanup operations that cannot be handled through ordinary provider resource management.

Its execution depends on the resource's lifecycle and Terraform's destruction behavior.

### 5.4 Failure handling

Provisioner execution introduces failure conditions.

Examples:

- Remote host unavailable.
- Authentication failure.
- Invalid command.
- Network interruption.
- Nonzero exit status.

A failed creation-time provisioner can cause Terraform to mark the resource as tainted for replacement in applicable Terraform workflows. Terraform's actual resource state and recovery behavior should be inspected before retrying.

The implementations simulate provisioner execution and represent failed operations explicitly.

### 5.5 Security considerations

Provisioner commands can introduce significant security risks.

Controls should include:

- Avoid hardcoded passwords and API tokens.
- Use protected variables and secret-management systems.
- Restrict command execution privileges.
- Validate externally supplied values.
- Avoid unsafe shell interpolation.
- Protect provisioner logs.
- Restrict network access.
- Prefer provider-native resources when available.

The example implementations store provisioner command references rather than executing arbitrary operating-system commands.

This avoids turning the learning examples into unrestricted command-execution systems.

## 6. Dynamic Blocks

### 6.1 Definition

A dynamic block generates repeated nested configuration blocks from a collection.

It is useful when a resource requires a variable number of nested configuration elements.

Common examples include:

- Security-group ingress rules.
- Security-group egress rules.
- Network access rules.
- Repeated listener configurations.
- Repeated routing configuration.

### 6.2 Dynamic block structure

A dynamic block uses:

- `dynamic`: Declares the generated nested block.
- `for_each`: Supplies the collection.
- `iterator`: Defines the iteration variable.
- `content`: Defines the generated configuration.

The logical structure is:

    Dynamic Block
         |
         v
      Collection
         |
         v
       Iterate
         |
         v
    Validate Entry
         |
         v
    Generate Nested Block
         |
         v
    Final Resource Configuration

### 6.3 Example scenario

An application security group requires two ingress rules.

| Rule | From port | To port | Protocol |
|---|---:|---:|---|
| HTTPS | 443 | 443 | TCP |
| Application | 8080 | 8080 | TCP |

Instead of duplicating the same nested block structure, the configuration can generate entries from a collection.

### 6.4 Validation

Dynamic block inputs should be checked for:

- Required attributes.
- Correct data types.
- Valid port ranges.
- Valid protocols.
- Duplicate rules.
- Maximum entry counts.
- Empty collections.
- Unexpected configuration values.

The five implementations demonstrate different levels of validation.

The PostgreSQL implementation stores dynamic block definitions separately from their generated entries and enforces an entry limit.

## 7. Terraform Planning and Execution

Terraform uses a plan-and-apply workflow.

    Configuration Files
            |
            v
    Provider Requirements
            |
            v
    Dependency Analysis
            |
            v
       State Comparison
            |
            v
       Terraform Plan
            |
            v
      Plan Inspection
            |
            v
       Terraform Apply
            |
            v
     Provider Operations
            |
            v
      State Persistence

### 7.1 Plan

The plan identifies proposed infrastructure changes.

Typical actions include:

- Create.
- Update.
- Replace.
- Destroy.
- No change.

A plan is a proposed operation set, not a guarantee that the infrastructure will remain unchanged until apply.

### 7.2 Apply

Apply executes the operations in dependency-aware order.

The operation can fail because of:

- Provider API errors.
- Insufficient permissions.
- Resource quota limits.
- Network failures.
- Provisioner failures.
- Concurrent infrastructure changes.
- State locking conflicts.

Terraform does not provide a general transactional rollback of external infrastructure changes. Successfully completed operations can remain in place when a later operation fails.

### 7.3 Saved plans

A saved plan allows an operator to inspect and approve proposed operations before execution.

A saved plan should be protected because it can contain sensitive information.

Its applicability also depends on the underlying configuration and state remaining suitable for execution.

The PostgreSQL model stores plan status, configuration hashes, state revisions and individual operations.

## 8. Implementation Architecture

The six deliverables use separate engineering perspectives.

| Deliverable | Main responsibility | Technical approach |
|---|---|---|
| Python | Infrastructure workflow simulation | Dataclasses, enums, dependency graph, JSON state |
| JavaScript | Asynchronous policy and event processing | EventEmitter, Promises, Maps, bounded concurrency |
| C++17 | Resource governance engine | STL containers, graph processing, explicit state transitions |
| Java 17 | Enterprise infrastructure service | Records, immutable policies, service classes, custom exceptions |
| PostgreSQL | Relational infrastructure governance | Constraints, triggers, procedures, views, recursive CTEs |
| README | Technical reference | Domain concepts, workflow, design decisions and limitations |

## 9. Python Implementation

The Python script defines the primary domain objects:

- `Resource`
- `Workspace`
- `Lifecycle`
- `Provisioner`
- `DynamicBlock`
- `PlanItem`
- `DependencyGraph`
- `TerraformSimulator`

### Important mechanisms

**DependencyGraph**

Uses topological sorting to determine a valid resource execution order.

**TerraformSimulator**

Coordinates resource registration, planning, applying, updates and destruction.

**Workspace**

Maintains separate resources, outputs and state revisions.

**Lifecycle**

Stores replacement and protection rules.

**DynamicBlock**

Expands and validates nested configuration entries.

**Provisioner**

Represents a creation or destruction command with a simulated failure condition.

### State persistence

The simulator writes workspace-specific JSON state files.

It uses a temporary file followed by replacement of the target file to reduce the risk of partially written state.

The implementation is a learning model. It does not implement remote backend state locking, provider APIs, state migration or Terraform's complete resource reconciliation engine.

## 10. JavaScript Implementation

The JavaScript implementation emphasizes asynchronous operations and event-driven execution.

### EventEmitter

The engine publishes events for:

- Workspace selection.
- Resource creation.
- Resource changes.
- Failed operations.
- Audit records.

This separates infrastructure operations from monitoring and event consumers.

### Promise-based execution

Independent resources are processed in bounded batches.

`Promise.allSettled()` collects every outcome in a batch rather than stopping at the first rejected promise.

The engine records failures and prevents later dependency waves from executing.

### LifecyclePolicy

The policy object evaluates changed attributes and determines whether an operation is:

- No-op.
- Update.
- Replace.

### Operation serialization

The operation mutex serializes apply operations within the process.

It is not a distributed lock and cannot coordinate multiple independent application processes.

The implementation demonstrates event-driven architecture rather than a complete Terraform provider runtime.

## 11. C++17 Implementation

The C++17 program emphasizes explicit resource modeling and predictable state transitions.

### Domain types

The implementation uses:

- `Resource`
- `Workspace`
- `Lifecycle`
- `Provisioner`
- `DynamicBlock`
- `PlanItem`
- `TerraformEngine`

### STL design

The dependency engine uses:

- `std::map` for deterministic resource ordering.
- `std::set` for unique dependencies.
- `std::vector` for ordered execution.
- `std::reverse` for reverse dependency destruction.

Topological ordering uses a set-based ready queue.

Its complexity is approximately:

\[
O((V+E)\log V)
\]

This provides deterministic processing order at the cost of additional logarithmic operations.

### State management

Each resource records its current state and version.

Destruction checks active dependents before permitting deletion.

The example deliberately protects the network resource using `preventDestroy`.

This illustrates the distinction between resource dependency ordering and lifecycle protection.

## 12. Java 17 Implementation

The Java implementation models infrastructure governance as an enterprise service.

### Records

Immutable records represent:

- Dynamic entries.
- Dynamic blocks.
- Provisioners.
- Lifecycle policies.
- Plan items.
- Audit events.

### Service separation

`TerraformGovernanceService` handles workspace selection, planning, applying, updating and destruction.

`AuditService` maintains ordered audit events.

`Workspace` owns resource state and dependency ordering.

`Resource` encapsulates infrastructure attributes and transitions.

### Validation and exceptions

Custom exception types distinguish:

- General Terraform failures.
- Configuration validation failures.
- Dependency failures.
- Provisioner failures.

This separation allows enterprise applications to handle different operational failures independently.

### Immutable configuration

The implementation uses `Map.copyOf()` and `Set.copyOf()` to reduce unintended changes to configuration and policy definitions.

Resource state remains mutable because infrastructure operations require explicit transitions.

The implementation is an in-memory model rather than a distributed enterprise state-management platform.

## 13. PostgreSQL Database Architecture

The SQL implementation stores Terraform governance information in a relational schema named `terraform_governance`.

### 13.1 Main entities

| Table | Responsibility |
|---|---|
| `organizations` | Organizational ownership |
| `projects` | Infrastructure projects |
| `repositories` | Terraform configuration repositories |
| `providers` | Provider requirements and versions |
| `workspaces` | Independent state contexts |
| `infrastructure_resources` | Managed infrastructure resources |
| `resource_dependencies` | Resource dependency relationships |
| `lifecycle_policies` | Lifecycle behavior |
| `provisioners` | Provisioner definitions and outcomes |
| `dynamic_blocks` | Repeated nested configuration definitions |
| `dynamic_block_entries` | Generated configuration entries |
| `terraform_plans` | Plan metadata and state revisions |
| `plan_operations` | Individual planned actions |
| `status_checks` | Automated validation outcomes |
| `governance_policies` | Organizational policy definitions |
| `plan_approvals` | Plan approval decisions |
| `audit_events` | Operational audit history |

### 13.2 Referential integrity

Foreign keys enforce relationships between organizations, projects, repositories, workspaces and resources.

Unique constraints prevent duplicate workspace names and resource addresses within a workspace.

Check constraints validate state versions, JSON structure and other domain restrictions.

### 13.3 Triggers

The implementation uses triggers for:

- Cross-workspace dependency prevention.
- Dynamic block entry limits.
- `prevent_destroy` enforcement on resource deletion.
- Resource state version validation.

These mechanisms protect database integrity even when records are modified outside the main application workflow.

### 13.4 Recursive CTE

`get_resource_dependency_tree()` uses a recursive CTE to traverse dependencies.

The recursive query maintains a path array to avoid revisiting resources.

This is useful for dependency reporting and infrastructure impact analysis.

### 13.5 Plan eligibility

`evaluate_plan_eligibility()` checks:

- Failed status checks.
- Pending status checks.
- Required approvals.
- Workspace state revision.
- Permitted plan status.

The sample database uses one required approval as its demonstration policy.

A production governance system should make the number of approvals and reviewer eligibility configurable by environment and operation risk.

### 13.6 Transactional application

`apply_terraform_plan()`:

1. Locks the plan record.
2. Acquires a workspace lock.
3. Evaluates plan eligibility.
4. Marks the plan as applying.
5. Processes operations in execution order.
6. Updates resource state.
7. Advances the workspace revision.
8. Records an audit event.
9. Releases the workspace lock.

On failure, the database transaction records the failure and rethrows the error.

Database rollback can protect relational changes made by the procedure. It cannot roll back external cloud operations that may already have completed.

The SQL script therefore models database-side governance and state tracking rather than executing actual AWS or other provider operations.

## 14. Important Terraform Distinctions

| Concept | Meaning | Primary concern |
|---|---|---|
| Dependency | Establishes resource ordering | Execution graph |
| Workspace | Separates state instances | State isolation |
| Lifecycle | Controls resource change behavior | Replacement and protection |
| Provisioner | Executes associated commands | External configuration |
| Dynamic block | Generates repeated nested configuration | Configuration reuse |
| Plan | Describes proposed infrastructure operations | Change visibility |
| Apply | Executes infrastructure operations | Infrastructure modification |
| State | Records managed infrastructure information | Reconciliation |

These concepts interact, but they solve different problems.

For example, a resource can have a valid dependency graph and still be blocked by `prevent_destroy`. A valid dynamic block does not guarantee that a provider accepts the resulting configuration. A successful plan does not guarantee that every operation will succeed during apply.

## 15. Production Security and Operational Limitations

### State security

Terraform state can contain:

- Passwords.
- API tokens.
- Private identifiers.
- Connection information.
- Sensitive resource attributes.

State storage must use encryption, access restrictions, audit logging and controlled recovery.

Marking an output as sensitive does not automatically remove its value from state.

### Provider security

Provider credentials should use controlled authentication mechanisms rather than hardcoded credentials.

Provider version constraints and dependency lock files should be maintained to support reproducible infrastructure operations.

### Lifecycle safety

`prevent_destroy` and `create_before_destroy` are operational controls, not complete disaster-recovery mechanisms.

Critical infrastructure requires backups, recovery procedures and external governance controls.

### Provisioner limitations

Provisioners introduce dependencies on operating systems, networking, authentication and command execution.

Provider-native resource management is usually more predictable.

### Workspace limitations

Workspaces separate state but do not automatically establish security boundaries.

Sensitive production environments should use appropriate backend, account and identity boundaries.

### Database limitations

The PostgreSQL implementation provides a relational governance model. It does not reproduce all Terraform state semantics, provider behavior, resource refresh operations or backend concurrency guarantees.

The Python, JavaScript, C++17 and Java programs are independent simulations and do not communicate with the PostgreSQL database.

## 16. Execution and Verification

### Python

Requirements:

- Python 3.10 or later.
- Standard library only.

Run the script directly with Python. It creates temporary workspace state files and removes the temporary directory after execution.

### JavaScript

Requirements:

- Node.js 18 or later.
- Standard library only.

Run with Node.js. The program uses asynchronous operations and prints audit events.

### C++17

Requirements:

- C++17-compatible compiler.

Compile with C++17 support. The program uses no external libraries.

### Java 17

Requirements:

- Java Development Kit 17.

Compile the single source file and run the `AdvancedTerraform` class.

### PostgreSQL

Requirements:

- PostgreSQL 15 or later.
- Permission to create the schema and extension.
- Permission to create functions, procedures, triggers and database objects.

Execute the complete SQL script in a dedicated learning database.

The script uses transactions for database-side operations and includes valid sample data, eligibility checks, expected validation failures and reporting queries.
