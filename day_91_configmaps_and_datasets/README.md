# ConfigMaps and Secrets: Configuration Management

## 1. Introduction

Configuration management separates application settings from application source code. It allows software to operate across development, staging, testing, and production environments without requiring environment-specific source-code modifications.

In containerized applications, configuration is commonly supplied through environment variables, mounted files, or configuration providers.

Kubernetes provides two related resources:

- **ConfigMap:** Stores non-confidential configuration data.
- **Secret:** Stores confidential configuration data.

Both resources decouple configuration from application images. Their purpose, sensitivity requirements, access controls, and security implications are different.

This project implements configuration-management workflows in Python, JavaScript, C++17, Java 17, and PostgreSQL.

## 2. Configuration Management Fundamentals

An application typically requires several configuration categories.

| Category | Examples | Appropriate storage |
|---|---|---|
| Application settings | Log level, feature flags | ConfigMap |
| Network settings | Service hostname, application port | ConfigMap |
| Database metadata | Database name, connection endpoint | ConfigMap |
| Database credentials | Username and password | Secret |
| Authentication material | API tokens, private keys | Secret |
| Environment overrides | Deployment-specific settings | Environment variables |
| Runtime defaults | Default timeout, fallback log level | Application defaults |

Configuration values should not be hardcoded into application source code or container images.

A typical deployment architecture is:

Application source code → Container image → Deployment configuration → ConfigMap and Secret → Environment variables or mounted files → Application runtime

The container image remains independent of environment-specific configuration.

## 3. ConfigMaps

A ConfigMap is a Kubernetes API resource used to store non-confidential configuration.

Typical examples include:

- Application port numbers
- Database hostnames
- Database names
- Logging levels
- Feature flags
- Service endpoints
- Application-specific operational settings

A ConfigMap can expose its data through:

1. Environment variables.
2. Environment-variable mappings.
3. Mounted configuration files.
4. Application access through the Kubernetes API, subject to permissions.

### 3.1 ConfigMap structure

A ConfigMap contains metadata and configuration data.

Important metadata includes:

- Resource name
- Namespace
- Labels
- Annotations
- Creation timestamp
- Immutable setting

Its data section contains key-value configuration entries.

For example, an application might require:

| Key | Value |
|---|---|
| APP_PORT | 8080 |
| DATABASE_HOST | postgres.internal |
| DATABASE_NAME | orders |
| LOG_LEVEL | INFO |
| CACHE_ENABLED | true |

These settings are operational configuration, not credentials.

### 3.2 ConfigMap lifecycle

A typical ConfigMap lifecycle is:

1. Define the resource.
2. Associate it with a namespace.
3. Populate configuration entries.
4. Reference it from an application deployment.
5. Inject values into the application.
6. Update the resource when configuration changes.
7. Reload or restart consumers when necessary.

A ConfigMap update does not guarantee that an application immediately uses the new value.

Environment variables injected into an existing container do not automatically change when their source ConfigMap changes. Mounted ConfigMap volumes can update eventually, but an application must reread the files to use the new configuration.

## 4. Secrets

A Secret is a Kubernetes resource intended for confidential configuration data.

Typical examples include:

- Database passwords
- API credentials
- Authentication tokens
- TLS private keys
- Client certificates
- External-service credentials

Secrets have a different security classification from ConfigMaps.

### 4.1 Secret representation

Kubernetes Secret data is commonly represented using Base64-encoded values.

Base64 is an encoding mechanism, not encryption.

Anyone with sufficient access to the underlying Secret can recover the original value.

Therefore, Base64 encoding must never be treated as a confidentiality control.

### 4.2 Secret security requirements

A secure Secret-management design should include:

- Restrictive Kubernetes RBAC permissions.
- Encryption at rest for Secret data.
- TLS for communication with the Kubernetes API.
- Restricted access to namespaces.
- Controlled service-account permissions.
- External secret management where appropriate.
- Credential rotation.
- Audit logging.
- Redaction of sensitive values from application logs.
- Restricted access to backups and diagnostic systems.

Kubernetes Secret objects do not automatically guarantee that sensitive data is encrypted in etcd. Encryption at rest must be configured separately.

### 4.3 Secret rotation

Secret rotation replaces an existing credential with a new credential.

A database credential rotation workflow typically follows these steps:

1. Generate a new credential securely.
2. Configure the database to accept the new credential.
3. Update the Secret.
4. Trigger application configuration reload or restart.
5. Verify successful authentication.
6. Revoke the previous credential after dependent applications have migrated.
7. Record the rotation event.

Credential rotation must account for application availability. Replacing a password without coordinating database and application states can cause authentication failures.

## 5. ConfigMaps and Secrets: Technical Distinctions

| Property | ConfigMap | Secret |
|---|---|---|
| Primary purpose | Non-sensitive configuration | Confidential configuration |
| Typical contents | Hostnames, ports, feature flags | Passwords, tokens, certificates |
| Kubernetes API resource | Yes | Yes |
| Namespace scoped | Yes | Yes |
| Environment injection | Supported | Supported |
| Volume mounting | Supported | Supported |
| Base64 representation | Not the defining mechanism | Commonly used for data representation |
| Encryption guarantee | No | No automatic encryption guarantee |
| Access restrictions | RBAC | RBAC |
| Rotation considerations | Configuration updates | Credential replacement and revocation |

The important distinction is information sensitivity, not the way the application consumes the value.

Both resources can provide environment variables or files. A password does not become safe merely because it is injected through an environment variable.

## 6. Environment Variables

Environment variables provide a convenient interface between deployment configuration and application processes.

For example, an application may consume:

- `APP_PORT`
- `DATABASE_HOST`
- `DATABASE_NAME`
- `DATABASE_USER`
- `DATABASE_PASSWORD`
- `LOG_LEVEL`

Environment variables allow the same executable to operate with different configuration values.

### 6.1 Configuration precedence

This project implements the following precedence:

1. Application defaults.
2. ConfigMap values.
3. Secret values.
4. Environment variables.
5. Explicit runtime overrides.

Higher-priority sources replace lower-priority values with the same key.

The resulting configuration can be represented as:

`Final Configuration = Defaults + ConfigMap + Secret + Environment + Runtime Overrides`

The merge operation must be followed by validation.

For example, an application may accept an application port from a ConfigMap but reject an environment override containing an invalid port.

### 6.2 Environment-variable limitations

Environment variables have several operational limitations:

- Existing process environments are generally immutable.
- Updating a source resource does not modify existing process environments.
- Environment variables can be exposed through process inspection or diagnostic endpoints.
- Values may accidentally appear in crash reports or logs.
- Environment variables have operating-system and runtime size constraints.

For highly sensitive credentials, mounted files or external secret-provider integrations may be more appropriate, depending on the application architecture.

## 7. Configuration Validation

Configuration validation prevents an application from activating an incomplete or unsafe configuration.

The implementations validate:

| Configuration | Validation |
|---|---|
| APP_PORT | Integer between 1 and 65535 |
| DATABASE_HOST | Required and non-empty |
| DATABASE_NAME | Required and non-empty |
| DATABASE_PASSWORD | Required where applicable and non-empty |
| Configuration key | Valid identifier |
| Resource name | Valid resource naming pattern |
| Configuration data | Non-empty key-value collection |

Validation should occur before configuration activation.

The preferred workflow is:

Candidate configuration → Merge sources → Validate → Activate → Record version

If validation fails, the previous valid configuration remains active.

This prevents a partially loaded configuration from disrupting a running application.

## 8. Resource Immutability and Versioning

Configuration resources can be treated as mutable or immutable.

A mutable resource permits updates to its data.

An immutable resource rejects data modification after creation.

Immutability is useful when configuration must remain stable throughout a deployment.

For example, a deployment may reference a version-specific ConfigMap. When a configuration change is required, a new resource can be created and the deployment updated to reference it.

Versioning provides a record of configuration changes.

A configuration version should identify:

- Resource identifier
- Version number
- Configuration entries
- Change timestamp
- Responsible identity
- Change reason

Versioning is particularly important for production incident investigation and rollback planning.

## 9. Python Implementation

The Python implementation models a configuration-management system using dataclasses, enumerations, dictionaries, exceptions, and object-oriented design.

### Main components

| Component | Responsibility |
|---|---|
| Identity | Represents an authorized user or application |
| Permission | Defines read, write, and delete permissions |
| ConfigurationResource | Common resource representation |
| ConfigMap | Represents non-sensitive configuration |
| Secret | Represents sensitive configuration |
| ConfigurationStore | Manages resource lifecycle |
| ConfigurationResolver | Combines configuration sources |
| Application | Maintains active runtime configuration |
| SecretRotation | Generates replacement credentials |
| AuditEvent | Records management operations |

### Configuration store

The store maintains separate dictionaries for ConfigMaps and Secrets.

A resource is identified by its namespace and name.

This avoids accidental collisions between resources belonging to different namespaces.

The store enforces:

- Permission checks.
- Duplicate-resource detection.
- Resource existence checks.
- Resource immutability.
- Configuration version increments.
- Secret value redaction in descriptions.

### Runtime configuration

The resolver merges the configuration sources according to the defined precedence.

The application receives a complete candidate configuration.

Only after validation succeeds does it replace its current configuration.

This demonstrates atomic application-level configuration activation.

The implementation uses the Python standard library and requires no external packages.

## 10. JavaScript Implementation

The JavaScript implementation uses an event-driven architecture based on Node.js.

Its primary design emphasis is configuration lifecycle events and asynchronous integration.

### Main components

| Component | Responsibility |
|---|---|
| Identity | Access-control identity |
| ConfigurationResource | Immutable resource representation |
| ConfigurationStore | Resource repository |
| ConfigurationPolicy | Validation rules |
| ConfigurationResolver | Configuration composition |
| ApplicationRuntime | Runtime configuration state |
| SecretRotationService | Secure credential generation |

### Event-driven behavior

`ConfigurationStore` extends Node.js `EventEmitter`.

It publishes events when resources are:

- Created.
- Updated.
- Deleted.

Applications or monitoring services can subscribe to these events.

For example, an update event can initiate a configuration reload workflow.

The implementation uses immutable resource objects and a `Map` for resource storage.

The application also uses frozen configuration snapshots.

### Asynchronous integration

The asynchronous task boundary demonstrates how configuration retrieval can be integrated with remote configuration providers.

In a real deployment, the provider could retrieve configuration from a secured API or external secret manager.

The implementation validates candidate configuration before replacing the active snapshot.

Failed validation does not increment the active configuration version.

## 11. C++17 Implementation

The C++17 implementation provides a strongly structured configuration governance model.

It emphasizes domain modeling, typed resources, STL containers, and explicit validation.

### Main components

| Component | Responsibility |
|---|---|
| Identity | Permission-bearing principal |
| ConfigurationResource | Resource metadata and values |
| ConfigurationStore | Resource persistence simulation |
| ConfigurationPolicy | Validation requirements |
| ConfigurationResolver | Configuration composition |
| ApplicationRuntime | Active configuration state |

The implementation uses:

- `enum class` for resource types and permissions.
- `struct` for identity and resource data.
- `std::map` for ordered configuration storage.
- `std::set` for permission and validation rules.
- `std::vector` for audit events.
- Exceptions for failure handling.

The resource store uses namespace-qualified keys.

Configuration updates construct and validate replacement resources before replacing existing values.

The runtime uses `std::map::swap` to activate a prepared configuration efficiently.

This approach reduces the risk of partially applied application settings.

The implementation uses only the C++17 standard library.

## 12. Java 17 Implementation

The Java implementation uses an enterprise-oriented architecture with explicit domain types, interfaces, immutable data, and service classes.

### Main components

| Component | Responsibility |
|---|---|
| Identity | Immutable security principal |
| AccessPolicy | Authorization contract |
| RoleBasedAccessPolicy | Permission enforcement |
| ConfigurationResource | Immutable configuration resource |
| ConfigurationRepository | Resource management |
| ConfigurationValidator | Validation interface |
| ProductionConfigurationValidator | Production validation policy |
| ConfigurationResolver | Configuration composition |
| ApplicationRuntime | Runtime activation |
| SecretRotationService | Credential generation |
| AuditEvent | Immutable audit record |

### Domain modeling

Java records represent identity and audit-event structures.

The resource class encapsulates its internal data and exposes unmodifiable collections.

The access-policy interface separates authorization logic from repository operations.

The validator interface separates configuration rules from configuration resolution.

This makes it possible to introduce different validation policies for development, staging, and production without changing the repository's resource-management responsibilities.

### Runtime state management

The application uses immutable configuration snapshots.

A new snapshot is activated only after validation.

A synchronized reload method ensures that concurrent reload operations do not interleave.

The active version is maintained using `AtomicLong`.

This approach provides a clear boundary between configuration preparation and activation.

## 13. PostgreSQL Implementation

The PostgreSQL implementation models configuration management as a relational workflow.

It separates resources, versions, configuration entries, identities, permissions, environment mappings, snapshots, and audit events.

### Database entities

| Table | Purpose |
|---|---|
| namespaces | Namespace definitions |
| identities | Application and administrator identities |
| identity_permissions | Namespace-specific permissions |
| configuration_resources | ConfigMap and Secret metadata |
| configuration_versions | Historical configuration versions |
| configuration_entries | Individual configuration values |
| environment_mappings | Configuration-to-environment mappings |
| configuration_audit | Management activity records |
| application_snapshots | Application configuration load history |

### Relational structure

The principal relationships are:

Namespaces → Configuration Resources → Configuration Versions → Configuration Entries

Identities → Identity Permissions

Configuration Resources → Environment Mappings

Configuration Resources → Application Snapshots

Configuration Resources → Audit Events

The database uses primary keys, foreign keys, unique constraints, check constraints, and indexes to enforce relational integrity.

### Database functions

The implementation provides the following functions:

| Function | Purpose |
|---|---|
| `create_configuration_resource` | Creates a ConfigMap or Secret and its initial version |
| `update_configuration_resource` | Creates a new configuration version |
| `validate_application_configuration` | Checks required application settings |
| `load_application_configuration` | Validates and records an application snapshot |

The resource-creation and update functions use transactions through PostgreSQL's transactional execution model.

### Database triggers

Two important integrity mechanisms are implemented.

**Resource timestamp trigger**

Updates the resource modification timestamp automatically.

**Immutability trigger**

Rejects changes to entries belonging to immutable resources.

A separate validation trigger ensures that Secret entries are marked sensitive and ConfigMap entries are not classified as sensitive.

### Reporting

The database provides views and queries for:

- Resource metadata.
- Current configuration keys.
- Secret-value redaction.
- Resource counts.
- Sensitive-key counts.
- Version history.
- Environment mappings.
- Configuration snapshots.
- Credential rotation status.
- Audit activity.

The current-configuration view deliberately excludes actual secret values.

The SQL demonstration stores values directly in database tables and is not a production-grade secret vault.

## 14. Configuration Deployment Workflow

A typical application deployment involves the following stages.

### Stage 1: Resource preparation

Create the namespace and define the ConfigMap and Secret resources.

### Stage 2: Access control

Assign the minimum permissions required by administrators and application service accounts.

### Stage 3: Deployment integration

Reference configuration resources from the Kubernetes Deployment specification.

The application can receive individual values through environment-variable mappings or consume configuration files through mounted volumes.

### Stage 4: Application initialization

The application retrieves its configuration, combines the required sources, and validates the result.

### Stage 5: Runtime activation

The application activates the validated configuration and records its version.

### Stage 6: Configuration update

A new ConfigMap or Secret version is prepared and deployed.

Applications are notified or restarted according to their configuration-consumption mechanism.

### Stage 7: Verification

The deployment checks application health, connectivity, authentication, and configuration validity.

### Stage 8: Recovery

If the new configuration is invalid, the deployment can return to the previously validated resource version.

## 15. Kubernetes Deployment Considerations

ConfigMaps and Secrets are normally referenced through Pod specifications.

Common consumption mechanisms include:

| Mechanism | ConfigMap | Secret |
|---|---|---|
| `env` | Supported | Supported |
| `envFrom` | Supported | Supported |
| Volume mounts | Supported | Supported |
| Application API access | Supported | Supported |

A Deployment can reference both resources independently.

This keeps non-sensitive configuration separate from credentials.

### Configuration update behavior

Different consumption mechanisms have different update characteristics.

| Consumption method | Update behavior |
|---|---|
| Environment variables | Existing processes retain their original values |
| Mounted ConfigMap volume | Updated files become available eventually |
| Mounted Secret volume | Updated files become available eventually |
| Application API watch | Application can react to observed resource changes |

A `subPath` volume mount does not receive automatic projected-volume updates.

Applications consuming mounted configuration files must also handle file replacement and reload safely.

## 16. Security Architecture

Configuration management is part of application security.

A secure implementation should address confidentiality, integrity, availability, and accountability.

### Confidentiality

Secret values must not be exposed through:

- Application logs.
- Error messages.
- Diagnostic endpoints.
- Public API responses.
- Unrestricted database queries.
- Container image layers.
- Source-control repositories.

### Integrity

Configuration updates should require appropriate authorization.

Configuration versions should be validated before activation.

Production deployments should use controlled deployment identities and auditable change processes.

### Availability

Applications should not activate incomplete configurations.

A failed configuration reload should preserve the last valid active configuration.

Credential rotation should be coordinated with dependent services.

### Accountability

Configuration changes should record:

- Actor identity.
- Resource identity.
- Operation type.
- Timestamp.
- Version.
- Change reason.
- Operation result.

Sensitive values must not be included in audit details.

## 17. Common Failure Scenarios

| Failure | Cause | Appropriate handling |
|---|---|---|
| Missing configuration | Required key not supplied | Reject activation |
| Invalid port | Incorrect numeric value | Validate before startup |
| Missing Secret | Resource unavailable | Fail safely |
| Unauthorized access | Insufficient permissions | Deny operation and audit |
| Immutable update | Attempt to change protected resource | Create a new resource version |
| Stale environment variable | Existing process retains old value | Restart or reload the application |
| Invalid credential rotation | Application and database credentials differ | Coordinate rotation and rollback |
| Namespace mismatch | Resource belongs to another namespace | Reject deployment |
| Secret exposure | Sensitive value appears in logs | Redact and investigate |
| Invalid configuration reload | Candidate configuration fails validation | Preserve active snapshot |

## 18. Performance and Operational Considerations

Configuration systems should avoid unnecessary API requests and excessive configuration reloads.

Important considerations include:

- Cache configuration that does not require frequent changes.
- Use resource watches rather than continuous polling where appropriate.
- Avoid loading unrelated Secrets into application containers.
- Keep configuration resources appropriately sized.
- Separate frequently changing settings from stable configuration.
- Use indexed resource metadata for database retrieval.
- Maintain efficient configuration-version lookup.
- Avoid logging complete configuration objects.
- Validate configuration once before activating a complete snapshot.
- Prevent concurrent reload operations from creating inconsistent application state.

Database version history and audit records also require retention policies.

Configuration data should be backed up securely, particularly when it includes sensitive information.

## 19. Limitations of the Demonstration

The five implementations simulate configuration-management behavior. They do not collectively constitute a production Kubernetes operator or a complete secret-management platform.

Specific limitations include:

1. The in-memory implementations do not persist resources across process restarts.
2. The code does not communicate directly with the Kubernetes API server.
3. The PostgreSQL demonstration does not encrypt Secret values.
4. The sample permission models are simplified compared with Kubernetes RBAC.
5. The Python and JavaScript demonstrations use simulated resource stores.
6. The C++ program demonstrates domain behavior rather than distributed configuration synchronization.
7. The Java implementation does not provide distributed locking.
8. Application configuration snapshots do not automatically guarantee consistency with external database credential changes.
9. Secret rotation requires coordination with the actual credential provider.
10. Application reload behavior depends on the mechanism used to consume configuration.

These limitations distinguish configuration-management concepts from the infrastructure and operational controls required for a production implementation.

## 20. Technical Concepts Covered

| Concept | Practical significance |
|---|---|
| Configuration externalization | Separates operational settings from application code |
| ConfigMap | Stores non-sensitive configuration |
| Secret | Stores confidential configuration |
| Environment injection | Supplies configuration to application processes |
| Configuration precedence | Resolves conflicting values from multiple sources |
| Namespace isolation | Separates resources between environments and workloads |
| RBAC | Restricts configuration access |
| Immutability | Prevents unintended resource modifications |
| Versioning | Supports traceability and rollback |
| Secret rotation | Replaces compromised or aging credentials |
| Validation | Prevents invalid configuration activation |
| Atomic reload | Prevents partially applied runtime settings |
| Audit logging | Records configuration-management operations |
| Resource monitoring | Detects configuration changes |
| Encryption at rest | Protects stored confidential information |
| Least privilege | Restricts access to necessary resources |

## 21. Cross-Language Implementation Comparison

| Language | Main engineering emphasis | Important mechanisms |
|---|---|---|
| Python | Configuration workflow simulation | Dataclasses, exceptions, dictionaries, resolver |
| JavaScript | Event-driven configuration management | EventEmitter, Maps, immutable snapshots, asynchronous operations |
| C++17 | Strongly typed configuration governance | STL containers, enums, classes, validation |
| Java 17 | Enterprise configuration architecture | Records, interfaces, immutable collections, service classes |
| PostgreSQL | Relational configuration governance | Schemas, constraints, triggers, functions, transactions, views |

Each implementation approaches the same configuration-management domain from a different engineering perspective.

The common architectural principle is that configuration resources, security decisions, runtime environment values, and application activation are separate responsibilities.

A ConfigMap provides non-sensitive settings. A Secret provides confidential settings. Environment variables and mounted files deliver those values to workloads. Validation determines whether a configuration is acceptable, while runtime activation determines when an application begins using it.
