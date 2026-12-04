# Kubernetes Multi-Service Application

## Project Description

This project implements a scalable multi-service application using Kubernetes concepts. It models the deployment and operation of a frontend, application API, PostgreSQL database, and Redis cache.

The architecture demonstrates workload management, internal networking, persistent storage, secret management, horizontal scaling, ingress routing, health monitoring, and automated recovery.

The implementations use five complementary perspectives:

| File | Engineering responsibility |
|---|---|
| Python | Repository-independent Kubernetes workload simulation and reconciliation |
| JavaScript | Event-driven infrastructure management and asynchronous scaling |
| C++17 | Resource-aware deployment and service-management engine |
| Java 17 | Enterprise-oriented Kubernetes platform with explicit domain models |
| PostgreSQL | Relational infrastructure inventory, scaling records, and operational reporting |

## Application Architecture

The application consists of four independently managed workloads.

| Component | Container image | Container port | Initial replicas |
|---|---|---:|---:|
| Frontend | nginx:1.27 | 80 | 2 |
| API | node:22-alpine or python:3.13-slim | 3000 or 8000 | 3 |
| PostgreSQL | postgres:17 | 5432 | 1 |
| Redis | redis:7.4 | 6379 | 1 |

The API is the application-processing layer. The frontend provides the external web interface. PostgreSQL maintains persistent application data, while Redis provides an internal caching service.

The logical architecture is:

    External Client
          |
          v
    Ingress Controller
          |
          +--------------------+
          |                    |
          v                    v
    Frontend Service       API Service
          |                    |
          v                    v
    Frontend Pods           API Pods
                               |
                    +----------+----------+
                    |                     |
                    v                     v
              Database Service       Cache Service
                    |                     |
                    v                     v
              PostgreSQL Pod           Redis Pod
                    |
                    v
              Persistent Volume
                    |
                    v
              Persistent Volume Claim

Kubernetes Services provide stable network endpoints even when individual pods are replaced. Deployments maintain the requested number of workload replicas.

## 1. Kubernetes Core Architecture

Kubernetes is a container orchestration platform. It manages application workloads across a cluster of worker nodes.

A cluster contains:

- **Control plane:** Maintains cluster state and coordinates scheduling and reconciliation.
- **Worker nodes:** Execute application pods.
- **Pods:** The smallest deployable Kubernetes workload units.
- **Containers:** Application processes running inside pods.
- **Namespaces:** Logical boundaries for organizing and managing resources.

The control plane includes several important components.

| Component | Responsibility |
|---|---|
| API Server | Exposes the Kubernetes API |
| Scheduler | Selects suitable nodes for pods |
| Controller Manager | Runs controllers that reconcile desired and observed state |
| etcd | Stores cluster configuration and state |
| Kubelet | Manages pods on worker nodes |
| Container Runtime | Executes container workloads |
| Kube-proxy | Implements Service networking behavior where applicable |

The implementations model selected control-plane responsibilities rather than implementing an actual Kubernetes control plane.

### Declarative resource management

Kubernetes uses declarative configuration.

A deployment declares the desired number of replicas, container image, ports, and resource requirements. Controllers continuously compare this desired state with the observed state.

The reconciliation principle is:

    Desired State
         |
         v
    Observe Actual State
         |
         v
    Calculate Difference
         |
         v
    Apply Corrective Action
         |
         v
    Verify Result

For example, if a deployment requests three replicas but one pod fails, the deployment controller attempts to restore three available replicas.

The Python, C++, and Java implementations model this recovery behavior. The JavaScript implementation additionally emits lifecycle events.

## 2. Deployments, Pods, and Containers

A Deployment manages replicated application workloads through ReplicaSets.

A Deployment specifies:

- Container image and version.
- Desired replica count.
- Container ports.
- CPU requests and limits.
- Memory requests and limits.
- Pod-template configuration.

A Pod contains one or more closely associated containers sharing networking and storage resources.

### Desired and observed replicas

Desired replicas represent the number of instances requested by the deployment.

Ready replicas represent the instances that have passed their readiness conditions and can receive traffic.

These values are not interchangeable.

For example:

| Measurement | Value |
|---|---:|
| Desired replicas | 3 |
| Running replicas | 3 |
| Ready replicas | 2 |
| Failed replicas | 1 |

The workload has three requested replicas but only two ready endpoints.

A Service should route traffic only to eligible endpoints.

### Resource requests and limits

CPU and memory requests influence scheduling. Limits constrain resource consumption.

The project uses:

| Workload | CPU request | CPU limit | Memory request | Memory limit |
|---|---:|---:|---:|---:|
| Frontend | 100m | 200m | 128 MiB | 256 MiB |
| API | 250m | 500m | 256 MiB | 512 MiB |
| Database | 500m | 1000m | 1024 MiB | 2048 MiB |
| Cache | 100m | 200m | 128 MiB | 256 MiB |

CPU values are expressed in millicores.

A CPU request of 250 millicores represents one-quarter of a CPU core.

Memory values are expressed in MiB.

A resource request greater than its corresponding limit is rejected by the implementations.

Production resource values must be determined through workload measurements, capacity planning, and performance testing.

## 3. Kubernetes Services and Internal Networking

Pods are replaceable. Their IP addresses can change during rescheduling, scaling, or recovery.

A Kubernetes Service provides a stable endpoint for accessing a group of pods.

The principal Service types are:

| Type | Purpose |
|---|---|
| ClusterIP | Internal cluster communication |
| NodePort | Exposes a service through a port on cluster nodes |
| LoadBalancer | Integrates with an external load-balancing implementation |
| ExternalName | Maps a service name to an external DNS name |

The project primarily uses ClusterIP Services.

The application exposes the following internal endpoints:

| Service | Port | Target |
|---|---:|---|
| frontend-service | 80 | Frontend port 80 |
| api-service | 80 | API port 3000 or 8000 |
| database-service | 5432 | PostgreSQL port 5432 |
| cache-service | 6379 | Redis port 6379 |

A Service selector identifies the pods belonging to its workload.

The Service does not permanently depend on individual pod IP addresses. Endpoint management follows the selected pods and their readiness state.

### Service discovery

Kubernetes provides DNS-based service discovery.

An application in the same namespace can access a service using its service name.

For example:

- `frontend-service`
- `api-service`
- `database-service`
- `cache-service`

A fully qualified service DNS name follows this pattern:

`service-name.namespace.svc.cluster.local`

The Python implementation exposes service endpoints through its `service_endpoints()` method.

The C++ implementation uses a service-to-deployment relationship and returns healthy pod endpoints.

The JavaScript and Java implementations validate service references before registering ingress routes.

## 4. Persistent Storage

Containers are generally treated as replaceable execution environments. Their writable container filesystems should not be the only location for important application data.

Kubernetes persistent storage separates application lifecycle from data lifecycle.

Two important resources are:

**PersistentVolume (PV):** Represents storage provisioned for use by workloads.

**PersistentVolumeClaim (PVC):** Represents an application's request for storage.

The project defines a PostgreSQL persistent volume and a corresponding claim.

| Property | Example |
|---|---|
| Volume | postgres-volume-01 |
| Claim | postgres-data |
| Capacity | 20 GiB requested |
| Storage class | standard |
| Access mode | ReadWriteOnce |
| Workload | PostgreSQL |

### Access modes

| Access mode | Meaning |
|---|---|
| ReadWriteOnce | Read-write mounting by a single node |
| ReadOnlyMany | Read-only mounting by multiple nodes |
| ReadWriteMany | Read-write mounting by multiple nodes |

ReadWriteOnce does not necessarily mean that only one pod can mount a volume. Multiple pods on the same node may be able to use it, depending on the storage implementation.

A PVC can remain Pending when suitable storage has not been provisioned or bound.

The PostgreSQL workload requires persistent storage because database data must survive pod replacement.

A production deployment must also consider:

- Storage provisioning.
- Volume expansion.
- Backup and restore.
- Encryption at rest.
- Storage performance.
- Availability-zone constraints.
- Database recovery procedures.

Persistent storage is not a substitute for backups.

## 5. Kubernetes Secrets and Configuration Management

Applications require credentials and other confidential configuration values.

Examples include:

- Database passwords.
- API credentials.
- Authentication tokens.
- Private certificates.
- TLS keys.

Kubernetes Secrets provide an API resource for storing sensitive configuration data.

The project models a database credential secret containing a username and password.

The implementations use secure random values for demonstration and mask secret values during inspection.

### Secret handling

A Secret should be exposed to workloads only when required.

Common delivery mechanisms include:

- Environment variables.
- Mounted files.
- Application-side secret retrieval.

Production deployments should apply:

- Encryption at rest.
- Restrictive RBAC policies.
- Namespace isolation.
- Secret rotation.
- Audit logging.
- External secret-management integration where appropriate.

Base64 encoding is not encryption. Kubernetes Secret data must not be treated as automatically confidential merely because it is stored in a Secret object.

The PostgreSQL implementation stores only secret metadata and external references. It deliberately excludes actual credential values.

This separation prevents the operational inventory database from becoming another repository of plaintext credentials.

## 6. Horizontal Pod Autoscaling

Horizontal Pod Autoscaling changes the number of pod replicas based on observed workload metrics.

The project implements CPU-based scaling.

The central calculation is:

\[
DesiredReplicas =
\left\lceil
CurrentReplicas \times
\frac{ObservedCPU}{TargetCPU}
\right\rceil
\]

The result is constrained by the configured minimum and maximum replica counts.

Example:

| Parameter | Value |
|---|---:|
| Current replicas | 3 |
| Observed CPU utilization | 140% |
| Target utilization | 70% |
| Calculated replicas | 6 |
| Minimum replicas | 2 |
| Maximum replicas | 10 |
| Final desired replicas | 6 |

The implementation uses a ceiling operation to avoid rounding down when additional capacity is required.

### HPA components

An HPA requires:

- A target Deployment or another supported scalable workload.
- Minimum replicas.
- Maximum replicas.
- Target utilization or another configured metric.
- An available metrics source.

CPU utilization is normally measured relative to CPU requests.

If CPU requests are missing or metrics are unavailable, CPU-based scaling may not operate as expected.

Kubernetes also uses scaling behavior and stabilization windows to avoid excessive replica fluctuations.

The project models the basic scaling calculation. It does not implement the complete Kubernetes autoscaling algorithm.

### Scaling responsibilities

The JavaScript implementation evaluates metrics asynchronously and publishes a scaling event.

The Python implementation calculates the required replica count and updates the deployment simulation.

The C++ implementation separates scaling calculation from deployment mutation.

The Java implementation uses an explicit `ScalingDecision` record.

PostgreSQL records the observed metrics, previous replica count, and desired replica count.

## 7. Ingress and External HTTP Routing

Ingress manages external HTTP and HTTPS access to Services.

An Ingress resource describes routing rules. An Ingress Controller implements those rules.

The project uses:

| Hostname | Path | Backend |
|---|---|---|
| app.example.com | / | frontend-service |
| app.example.com | /api | api-service |

A request to `/` reaches the frontend.

A request to `/api/users` reaches the API.

The implementations use longest-prefix matching to select the most specific matching route.

For example:

    app.example.com/
          |
          +----> frontend-service

    app.example.com/api
          |
          +----> api-service

A production deployment requires an installed Ingress Controller. Creating an Ingress resource without a controller does not independently provide external routing.

Production ingress configuration should include:

- TLS termination.
- Certificate management.
- Hostname validation.
- Request-size restrictions.
- Rate limiting.
- Authentication where required.
- Network security controls.

Ingress is intended for HTTP and HTTPS routing. Other protocols may require different networking resources.

## 8. Health Checks and Application Recovery

Kubernetes supports three major probe types.

| Probe | Purpose |
|---|---|
| Startup probe | Determines whether application initialization has completed |
| Liveness probe | Determines whether a container should be restarted |
| Readiness probe | Determines whether a pod should receive traffic |

These probes address different operational problems.

A failed readiness probe removes a pod from eligible service endpoints.

A failed liveness probe can cause the container to restart.

A startup probe protects applications that need additional initialization time.

### Failure and recovery workflow

The implementations simulate a pod failure.

The lifecycle is:

    Running
       |
       v
    Failed
       |
       v
    Removed From Ready Endpoints
       |
       v
    Controller Reconciliation
       |
       v
    Replacement Pod
       |
       v
    Running and Ready

The simulation replaces failed pods to maintain the desired replica count.

In actual Kubernetes, a Deployment controller manages ReplicaSets, which create replacement pods. Scheduling, image pulling, container startup, and readiness checks determine when the replacement becomes available.

The database health view compares desired replicas with observed ready replicas.

A difference indicates a reconciliation requirement.

## 9. Implementation Details

### Python: Workload simulation

The Python script uses dataclasses and enumerations to model Kubernetes resources.

Important classes include:

| Class | Responsibility |
|---|---|
| Container | Defines container configuration |
| ResourceRequirements | Validates CPU and memory |
| Pod | Manages pod lifecycle |
| KubernetesService | Models internal networking |
| PersistentVolumeClaim | Validates storage requests |
| Secret | Represents confidential configuration |
| IngressRule | Validates external routes |
| HorizontalPodAutoscaler | Calculates scaling decisions |
| KubernetesCluster | Coordinates cluster resources |

Dictionaries provide resource lookup by name.

Lists maintain deployment pods and ingress rules.

Sets are available for extending validation and uniqueness checks.

The reconciliation method replaces failed pods while preserving the configured replica count.

The implementation uses only the Python standard library.

### JavaScript: Event-driven infrastructure management

The JavaScript implementation uses Node.js and its EventEmitter capability.

The application publishes events for:

- Deployment creation.
- Service creation.
- Ingress creation.
- Scaling.
- Pod failure.
- Deployment reconciliation.

The `Map` data structure provides efficient resource lookup.

The `SecretStore` uses private class fields to prevent direct external access to stored credentials.

The asynchronous scaling method separates metric evaluation from application reporting.

Ingress resolution uses longest-prefix matching.

The event-driven design makes it possible to integrate monitoring, auditing, and external infrastructure operations without coupling those concerns directly to workload objects.

### C++17: Infrastructure management engine

The C++ implementation emphasizes explicit domain modeling and resource management.

Its main types are:

- `ResourceRequirements`
- `ContainerSpec`
- `Pod`
- `Deployment`
- `Service`
- `PersistentVolumeClaim`
- `SecretMetadata`
- `IngressRule`
- `HorizontalPodAutoscaler`
- `KubernetesCluster`

The cluster uses `std::map` for named resource lookup and `std::unique_ptr` for deployment ownership.

The `Deployment` class manages pod creation, scaling, failure, and reconciliation.

The HPA evaluates metrics separately from deployment mutation.

The implementation uses STL algorithms for endpoint filtering and `std::clamp` to enforce scaling boundaries.

### Java 17: Enterprise platform model

The Java implementation uses records, enumerations, immutable collections, service classes, and explicit domain objects.

Its principal components are:

- `KubernetesPlatform`
- `DeploymentService`
- `Deployment`
- `Pod`
- `Service`
- `SecretStore`
- `IngressController`
- `HorizontalPodAutoscaler`

The `ScalingDecision` record represents the result of policy evaluation.

`DeploymentService` centralizes deployment registration and lookup.

The platform separates infrastructure inventory from operational behavior.

The asynchronous reconciliation example uses `CompletableFuture` and an explicitly managed executor service.

The `SecretStore` does not expose its underlying credential map. Inspection returns masked values.

### PostgreSQL: Infrastructure inventory and reporting

The SQL implementation uses the `k8s_management` schema.

Its relational model includes:

| Table | Purpose |
|---|---|
| clusters | Cluster inventory |
| namespaces | Namespace management |
| cluster_nodes | Worker-node capacity |
| deployments | Desired workload configuration |
| pods | Observed workload instances |
| services | Internal networking |
| persistent_volumes | Storage inventory |
| persistent_volume_claims | Storage requests |
| secret_metadata | Secret references |
| secret_key_metadata | Secret key inventory |
| ingress_rules | External HTTP routing |
| horizontal_pod_autoscalers | Scaling policies |
| scaling_events | Scaling history |
| health_checks | Health observations |
| cluster_events | Operational audit events |

Foreign keys enforce resource relationships.

Check constraints enforce valid resource values, ports, replica counts, and storage capacities.

Indexes support pod lookup, service discovery reporting, and recent operational-event retrieval.

The `deployment_health` view aggregates observed pod state against desired replicas.

The `calculate_desired_replicas` function implements the HPA replica calculation.

The `evaluate_autoscaling` procedure records a scaling decision and updates the desired replica count transactionally.

The database records desired and observed infrastructure state. It does not directly create Kubernetes pods.

A Kubernetes controller or deployment-management service must apply the resulting state to the actual cluster.

## 10. Important Kubernetes Distinctions

Several Kubernetes resources participate in the same application lifecycle but have separate responsibilities.

| Resource | Primary responsibility |
|---|---|
| Pod | Runs application containers |
| Deployment | Maintains replicated application workloads |
| ReplicaSet | Maintains a requested number of pod replicas |
| Service | Provides stable networking and service discovery |
| PersistentVolume | Represents provisioned storage |
| PersistentVolumeClaim | Requests persistent storage |
| Secret | Stores sensitive configuration |
| ConfigMap | Stores non-confidential configuration |
| HPA | Adjusts workload replica counts |
| Ingress | Defines external HTTP and HTTPS routing |
| Ingress Controller | Implements ingress routing |
| Namespace | Organizes and isolates resources |
| NetworkPolicy | Controls pod network communication |

These resources are complementary rather than interchangeable.

For example, a Deployment does not provide stable networking. A Service does not manage persistent database storage. An Ingress resource does not automatically install an Ingress Controller.

## 11. Security and Reliability Considerations

A production Kubernetes application must address infrastructure and application security together.

### Container security

- Use trusted container registries.
- Pin image versions or immutable digests.
- Avoid unnecessary root privileges.
- Use minimal container images.
- Scan container images for vulnerabilities.
- Define resource requests and limits.
- Apply appropriate seccomp and security-context policies.

### Access control

- Use Role-Based Access Control.
- Grant minimum required permissions.
- Avoid unnecessary cluster-admin access.
- Restrict Secret access.
- Separate development, staging, and production namespaces.
- Audit privileged operations.

### Network security

- Apply NetworkPolicies.
- Restrict database access to authorized workloads.
- Enable TLS for external communication.
- Use controlled ingress routing.
- Avoid exposing internal database and cache services externally.

### Availability

- Distribute replicas across worker nodes.
- Configure readiness and liveness probes.
- Use PodDisruptionBudgets.
- Apply appropriate topology spread constraints.
- Monitor node capacity.
- Configure persistent-volume backups.
- Test disaster recovery.

### Operational monitoring

Important metrics include:

- Desired and ready replicas.
- Pod restart counts.
- CPU utilization.
- Memory utilization.
- Request latency.
- HTTP error rates.
- Storage capacity.
- Persistent-volume health.
- Database connection utilization.
- Ingress request volume.

The SQL schema stores several of these operational observations. A complete production monitoring platform requires external metric collection, alerting, and visualization.

## 12. Validation and Failure Scenarios

The implementations include checks for common configuration and operational failures.

| Failure condition | Expected behavior |
|---|---|
| Invalid container port | Reject container configuration |
| CPU request greater than limit | Reject resource configuration |
| Memory request greater than limit | Reject resource configuration |
| Zero replicas | Reject deployment scaling |
| Unknown deployment | Raise an error |
| Duplicate service | Reject registration |
| Missing service backend | Reject ingress configuration |
| Invalid ingress path | Reject route |
| Duplicate ingress route | Reject registration |
| Insufficient volume capacity | Reject storage binding |
| Invalid storage access mode | Reject storage request |
| Invalid CPU metric | Reject autoscaling calculation |
| Failed pod | Remove from ready endpoints and reconcile |
| Missing secret key | Return an error |
| Unavailable metrics | Require operational investigation |

These scenarios distinguish configuration validation from runtime recovery.

A valid resource configuration does not guarantee that the cluster has enough physical capacity to schedule the workload.

Similarly, a successfully calculated HPA replica count does not guarantee that the cluster can schedule every requested pod.

## 13. Performance Considerations

The project uses in-memory collections for resource management in the programming-language implementations.

| Implementation | Main lookup approach | Relevant complexity |
|---|---|---|
| Python | Dictionary lookup | Average O(1) |
| JavaScript | Map lookup | Average O(1) |
| C++17 | Ordered map lookup | O(log n) |
| Java 17 | HashMap and LinkedHashMap | Average O(1) |
| PostgreSQL | Indexed relational queries | Depends on query plan and index selectivity |

Pod endpoint discovery requires examining the pods belonging to a deployment.

Its time complexity is O(n), where n represents the number of pods in that deployment.

Ingress longest-prefix matching sorts matching routes in the JavaScript implementation. Its sorting cost is O(r log r), where r represents the number of matching routes.

The C++ implementation scans routes and selects the longest matching prefix in O(r).

The Java implementation performs a stream-based route evaluation.

The PostgreSQL implementation uses relational joins, partial indexes, aggregate filters, and indexed retrieval to support operational reporting.

For a large production cluster, an in-memory simulation is not a replacement for Kubernetes API controllers, etcd, scheduler operations, or distributed monitoring systems.

## 14. Execution Requirements

### Python

- Python 3.10 or later.
- No external dependencies.

Run the file using the Python interpreter.

### JavaScript

- Node.js 20 or later.
- No npm dependencies.

Run the file using Node.js.

### C++17

- A compiler supporting C++17.
- Standard C++ library.

Compile with C++17 support and execute the resulting program.

### Java 17

- JDK 17 or later.
- No third-party libraries.

Compile and execute `KubernetesEnterprise.java`.

### PostgreSQL

- PostgreSQL 15 or later.
- Permission to create a schema, tables, types, functions, procedures, and triggers.

Execute the SQL script against a dedicated development database.

The script creates a separate `k8s_management` schema and populates it with demonstration records.

## 15. Implementation Limitations

These five implementations are executable domain simulations and an infrastructure inventory model. They do not independently deploy containers to a real Kubernetes cluster.

The following responsibilities require actual Kubernetes resources and infrastructure integrations:

- Container image pulling and execution.
- Pod scheduling.
- Real service networking.
- Persistent-volume provisioning.
- Ingress Controller installation.
- TLS certificate issuance.
- Kubernetes API authentication.
- RBAC enforcement.
- NetworkPolicy enforcement.
- Actual HPA metric collection.
- Container health-probe execution.
- Distributed workload reconciliation.

The Python, JavaScript, C++17, and Java 17 programs simulate selected Kubernetes lifecycle operations.

The PostgreSQL implementation provides a relational record of infrastructure configuration and observed state.

In an operational architecture, Kubernetes remains responsible for managing the actual cluster. External application services and databases can provide inventory, policy evaluation, audit, reporting, and deployment-management capabilities without replacing the Kubernetes control plane.
