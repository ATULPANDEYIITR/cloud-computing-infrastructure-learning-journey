# Kubernetes Networking: CNI, Pod Networking, Network Policies, Ingress and Service Communication

## 1. Technical Scope

Kubernetes networking provides communication between Pods, Services, Nodes, and external clients. Its architecture separates address allocation, packet forwarding, service discovery, traffic distribution, and network access control.

A Kubernetes cluster does not rely on a single networking mechanism. Different components cooperate to provide connectivity and enforce communication boundaries.

The implementations in this repository model five technical areas:

| Area | Responsibility |
|---|---|
| CNI | Pod network attachment and IP allocation |
| Pod networking | Direct communication between Pods |
| NetworkPolicy | Ingress and egress traffic restrictions |
| Services | Stable service addresses and endpoint selection |
| Ingress | HTTP and HTTPS routing into cluster Services |

The five source implementations provide different engineering perspectives:

- Python: Repository-independent cluster networking simulation.
- JavaScript: Event-driven networking and asynchronous endpoint handling.
- C++17: Efficient network connectivity and policy evaluation.
- Java 17: Enterprise domain model with explicit validation and auditing.
- PostgreSQL: Relational representation of networking resources, policies, and connection events.

## 2. Kubernetes Networking Architecture

The fundamental networking architecture can be represented as:

Cluster
|
+-- Nodes
|   |
|   +-- CNI Plugin
|   |   |
|   |   +-- Pod Network Interface
|   |   +-- IP Address Allocation
|   |   +-- Routing
|   |
|   +-- Pods
|       |
|       +-- Containers
|       +-- Pod IP
|       +-- Container Ports
|
+-- Services
|   |
|   +-- ClusterIP
|   +-- Endpoint Selection
|   +-- Service Discovery
|
+-- Network Policies
|   |
|   +-- Ingress Rules
|   +-- Egress Rules
|
+-- Ingress Controller
    |
    +-- Host Routing
    +-- Path Routing
    +-- Backend Services

The architecture distinguishes the Kubernetes control plane from the data plane.

**Control plane**

The Kubernetes API server stores networking resource definitions. Controllers reconcile the desired configuration with observed cluster state.

**Data plane**

The data plane handles actual packet forwarding, network filtering, service traffic distribution, and connectivity between endpoints.

A networking resource existing in the API does not independently guarantee that packets can travel successfully.

## 3. Container Network Interface (CNI)

### 3.1 Definition

The Container Network Interface is a specification defining how container runtime environments interact with network plugins.

CNI plugins configure network connectivity for container workloads.

A Kubernetes cluster commonly uses a CNI-compatible networking implementation to attach Pods to the cluster network.

Examples of CNI implementations include:

- Calico
- Cilium
- Flannel
- Antrea
- Weave Net

These implementations differ in routing, encapsulation, network policy enforcement, observability, and performance characteristics.

### 3.2 CNI workflow

A simplified Pod networking workflow is:

1. A Pod is scheduled onto a Node.
2. The container runtime prepares the Pod sandbox.
3. The runtime invokes the configured CNI plugin.
4. The plugin configures the network interface.
5. An IP address is allocated.
6. Routes and other required network settings are configured.
7. The Pod receives network connectivity.

The exact implementation depends on the runtime and networking plugin.

### 3.3 Pod CIDR

A Pod CIDR represents an IP address range allocated for Pod networking.

Example:

- Cluster Pod CIDR: `10.244.0.0/16`
- Worker 1 Pod CIDR: `10.244.1.0/24`
- Worker 2 Pod CIDR: `10.244.2.0/24`
- Worker 3 Pod CIDR: `10.244.3.0/24`

The cluster networking implementation must prevent conflicting address allocation.

The Python, JavaScript, and C++ programs implement simplified IPv4 address pools. They allocate unique addresses and detect pool exhaustion.

The PostgreSQL implementation stores Pod addresses and CNI allocation history.

### 3.4 CNI responsibilities

| Responsibility | Description |
|---|---|
| Interface configuration | Attaches network interfaces |
| Address allocation | Assigns Pod IP addresses |
| Routing | Establishes connectivity paths |
| Network isolation | Depends on plugin capabilities and configuration |
| Cleanup | Releases networking resources |
| Policy enforcement | Supported by compatible networking implementations |

CNI does not itself define every aspect of Kubernetes Service discovery or Ingress routing.

### 3.5 Implementation limitations

The programs simulate IP allocation and network resource management. They do not create actual Linux network namespaces, virtual Ethernet pairs, routes, iptables rules, eBPF programs, or packet-processing pipelines.

The simulations use IPv4 and deliberately exclude IPv6, dual-stack address allocation, and real CNI plugin invocation.

## 4. Pod Networking

### 4.1 Pod network identity

Every normally networked Pod receives its own IP address.

Containers inside the same Pod share the Pod network namespace and can communicate through localhost.

For example:

| Pod | Address | Node |
|---|---|---|
| frontend-01 | 10.244.1.10 | worker-01 |
| backend-01 | 10.244.2.10 | worker-02 |
| database-01 | 10.244.3.10 | worker-03 |

Pod communication is not restricted to containers on the same Node.

A cluster networking implementation must provide the required connectivity between Pods across Nodes.

### 4.2 Pod-to-Pod communication

A typical application communication path is:

Frontend Pod
    |
    | TCP connection
    v
Backend Pod
    |
    | TCP connection
    v
Database Pod

Each connection involves:

- Source Pod address.
- Destination Pod address.
- Destination port.
- Transport protocol.
- Routing and packet forwarding.
- Applicable ingress and egress policies.

The implementations validate Pod state, IP address membership, destination ports, and network policy decisions.

### 4.3 Container ports

A container port describes a port exposed by a container.

A Pod can expose multiple ports and protocols.

For example:

| Application | Port | Protocol |
|---|---:|---|
| Frontend | 3000 | TCP |
| Backend | 8080 | TCP |
| PostgreSQL | 5432 | TCP |
| Monitoring | 9090 | TCP |

A container port declaration does not itself publish a service externally or create a firewall rule.

### 4.4 Cross-node networking

When two Pods reside on different Nodes, their packets must traverse the cluster networking infrastructure.

Depending on the CNI implementation, communication may use:

- Direct routing.
- Overlay networking.
- VXLAN encapsulation.
- Geneve encapsulation.
- eBPF-based forwarding.
- Other plugin-specific mechanisms.

Encapsulation can simplify routing across networks that do not have direct Pod CIDR routes, but it introduces additional packet-processing overhead.

## 5. Kubernetes Services

### 5.1 Purpose

Pod addresses are not stable application identities.

Pods can be deleted, recreated, rescheduled, and replaced. Their IP addresses can change.

A Kubernetes Service provides a stable network abstraction for accessing a group of Pods.

A Service typically uses a label selector to identify its backend Pods.

### 5.2 Service architecture

Frontend Pod
    |
    v
backend-service
    |
    | Stable ClusterIP
    v
Service traffic distribution
    |
    +---- backend-01
    |
    +---- backend-02
    |
    +---- backend-03

The Service provides a stable access point while the actual backend endpoints change.

### 5.3 Service ports

Three different port concepts must be distinguished:

| Field | Meaning |
|---|---|
| `port` | Port exposed by the Service |
| `targetPort` | Destination port on the selected Pod |
| `nodePort` | Port exposed on cluster Nodes for NodePort Services |

Example:

A backend application listens on TCP port 8080.

Its Service exposes TCP port 80.

A request to the Service on port 80 is directed to an appropriate backend endpoint on port 8080.

### 5.4 Service types

**ClusterIP**

The default Service type. It exposes a stable internal cluster IP.

**NodePort**

Exposes a Service through a port on cluster Nodes.

**LoadBalancer**

Requests an external load balancer integration through the relevant infrastructure provider or implementation.

### 5.5 Endpoint management

A Service requires eligible backend endpoints.

EndpointSlices are the modern Kubernetes API mechanism for representing Service endpoints efficiently.

The sample implementations use simplified endpoint collections rather than implementing the complete EndpointSlice API.

The JavaScript implementation uses asynchronous endpoint selection and reconciliation.

The Java implementation maintains an explicit service endpoint map.

The PostgreSQL implementation uses the `service_endpoints` table.

A Service with no ready endpoints can exist successfully while application requests still fail.

### 5.6 DNS-based service discovery

Kubernetes provides DNS-based discovery through cluster DNS.

A typical fully qualified Service DNS name is:

`backend-service.production.svc.cluster.local`

Applications can use the Service name rather than tracking changing Pod IP addresses.

The DNS name identifies the Service, not a permanently assigned backend Pod.

## 6. NetworkPolicy

### 6.1 Purpose

NetworkPolicy controls permitted network communication between Pods and other network peers.

It provides network-level isolation based on:

- Pod selectors.
- Namespace selectors.
- IP blocks.
- Ingress rules.
- Egress rules.
- Protocols.
- Destination or source ports.

NetworkPolicy enforcement requires a networking implementation that supports Kubernetes NetworkPolicy.

Creating a NetworkPolicy resource does not guarantee enforcement if the network implementation does not support it.

### 6.2 Ingress policy

Ingress describes traffic entering a selected Pod.

Example:

A database Pod should accept connections only from backend Pods.

Database ingress policy:

- Selected Pod: `app=database`
- Allowed source: `app=backend`
- Namespace: `production`
- Protocol: TCP
- Port: 5432

The resulting communication rules are:

| Source | Destination | Decision |
|---|---|---|
| Frontend | Backend | Allowed |
| Frontend | Database | Denied |
| Backend | Database | Allowed |
| Monitoring | Database | Denied |

### 6.3 Egress policy

Egress describes traffic leaving a selected Pod.

For example, an application Pod may be restricted to:

- Database connections on TCP 5432.
- DNS traffic to approved DNS endpoints.
- HTTPS connections to approved external destinations.

An egress policy can prevent an application from establishing unauthorized outbound connections.

### 6.4 Policy isolation

A critical Kubernetes NetworkPolicy behavior is that ingress and egress isolation are independent.

A Pod becomes ingress-isolated when a NetworkPolicy selects it for ingress.

A Pod becomes egress-isolated when a NetworkPolicy selects it for egress.

If a Pod is not isolated for a direction, traffic in that direction is unrestricted by NetworkPolicy, subject to other networking controls.

### 6.5 Additive policy behavior

Kubernetes NetworkPolicies do not implement a general ordered deny-overrides-allow firewall model.

For an isolated direction, traffic is allowed when it matches an applicable allow rule in at least one NetworkPolicy selecting the Pod.

The permissions from multiple applicable policies are combined additively.

For example:

Policy A allows frontend Pods to access backend Pods.

Policy B allows monitoring Pods to access backend Pods.

Both permissions can coexist.

The Python, JavaScript, C++, and Java implementations model this additive behavior.

They deliberately avoid introducing a generic explicit-deny rule that would incorrectly imply standard Kubernetes NetworkPolicy semantics.

### 6.6 NetworkPolicy limitations

Standard Kubernetes NetworkPolicy primarily governs traffic involving Pods.

It does not provide every possible network security function.

It does not inherently replace:

- Application authentication.
- TLS encryption.
- Web Application Firewalls.
- Identity-aware access control.
- Host firewalls.
- Cloud network security groups.
- Service mesh authorization.

Support for some advanced capabilities depends on the networking implementation.

## 7. Ingress

### 7.1 Definition

Ingress is a Kubernetes API resource that defines HTTP and HTTPS routing rules for accessing Services from outside the cluster.

An Ingress resource describes routing configuration. An Ingress controller implements the actual routing behavior.

Common implementations include:

- NGINX Ingress Controller.
- Traefik.
- HAProxy-based controllers.
- Other compatible controllers.

### 7.2 Ingress architecture

External Client
    |
    v
External Load Balancer
    |
    v
Ingress Controller
    |
    +---- Host: application.example.com
    |
    +---- Path: /api
    |
    v
backend-service
    |
    +---- backend-01
    |
    +---- backend-02

### 7.3 Host-based routing

A host-based rule selects a backend according to the requested hostname.

Example:

`application.example.com`

A controller can route requests for this hostname to the corresponding Service.

### 7.4 Path-based routing

Path-based routing selects a backend according to the requested URL path.

Example:

| Host | Path | Backend |
|---|---|---|
| application.example.com | /api | backend-service |
| application.example.com | /admin | admin-service |

Path matching behavior depends on the configured path type.

Kubernetes defines:

- Exact.
- Prefix.
- ImplementationSpecific.

Prefix matching follows path-element semantics rather than arbitrary string-prefix matching. The standalone programs use simplified path-prefix matching and should not be treated as complete Ingress controller implementations.

### 7.5 Ingress versus Service

Ingress and Service have different responsibilities.

| Feature | Service | Ingress |
|---|---|---|
| Primary purpose | Stable service access | External HTTP/HTTPS routing |
| Backend selection | Service selector and endpoints | Routes to a Service |
| Stable internal address | Yes, for ClusterIP | Not its primary purpose |
| Host routing | No | Yes |
| Path routing | No | Yes |
| Controller required | Service networking implementation | Ingress controller |

Ingress does not replace Services. It commonly routes requests to Services.

## 8. Service Communication and Traffic Flow

Consider an enterprise application consisting of three components:

| Component | Function | Port |
|---|---|---:|
| Frontend | User-facing application | 3000 |
| Backend | Application API | 8080 |
| Database | Persistent storage | 5432 |

The expected communication architecture is:

Client
  |
  v
Ingress Controller
  |
  v
Frontend Service
  |
  v
Frontend Pod
  |
  v
Backend Service
  |
  v
Backend Pod
  |
  v
Database Service
  |
  v
Database Pod

NetworkPolicy rules should restrict communication to the required application relationships.

The frontend should not directly access the database.

The backend should be permitted to access the database.

This architecture applies the principle of least privilege to application networking.

## 9. Implementation Architecture

### 9.1 Python implementation

The Python implementation uses dataclasses, enumerations, dictionaries, and sets to model cluster resources.

Its main components are:

| Component | Responsibility |
|---|---|
| `CNINetwork` | Pod CIDR and address allocation |
| `Pod` | Pod identity, labels, status, and ports |
| `NetworkPolicy` | Pod selection and policy rules |
| `NetworkRule` | Peer and port matching |
| `Service` | Stable service configuration |
| `IngressRule` | Host and path routing |
| `KubernetesCluster` | Cluster orchestration |

The cluster provides methods for:

- Creating and deleting Pods.
- Allocating and releasing IP addresses.
- Creating Services.
- Reconciling Service endpoints.
- Evaluating ingress and egress policies.
- Resolving Service DNS names.
- Routing ingress requests.
- Producing network diagnostics.

The `diagnose()` method identifies Services without eligible endpoints and reports network resource counts.

### 9.2 JavaScript implementation

The JavaScript implementation emphasizes event-driven processing.

Its architecture includes:

| Component | Responsibility |
|---|---|
| `CNIAddressPool` | Address management |
| `Pod` | Pod resource representation |
| `ClusterService` | Service and endpoint state |
| `NetworkPolicy` | Policy matching |
| `IngressController` | HTTP routing simulation |
| `KubernetesNetwork` | Event-driven orchestration |

Node.js `EventEmitter` publishes network lifecycle events.

The system records events such as:

- `POD_CREATED`
- `POD_DELETED`
- `SERVICE_CREATED`
- `POLICY_CREATED`
- `SERVICE_CONNECTED`
- `SERVICE_UNAVAILABLE`

The asynchronous `accessService()` and `healthCheck()` methods demonstrate non-blocking endpoint processing.

Service reconciliation removes deleted Pods from endpoint collections.

### 9.3 C++17 implementation

The C++ implementation focuses on efficient policy evaluation and domain modeling.

Its principal components are:

| Component | Responsibility |
|---|---|
| `CNIAddressPool` | IP allocation |
| `Pod` | Pod state and network identity |
| `NetworkRule` | Peer matching |
| `NetworkPolicy` | Pod selection |
| `Service` | Service endpoint state |
| `IngressRoute` | Host and path configuration |
| `KubernetesNetwork` | Connectivity evaluation |

The implementation uses:

- `std::map` for indexed resource collections.
- `std::set` for allocated addresses and policy types.
- `std::vector` for policy and ingress rule collections.
- STL algorithms for selector evaluation and route matching.
- Exceptions for invalid configuration and missing resources.

The connectivity evaluator separately evaluates ingress and egress isolation.

This avoids treating an allowed ingress connection as sufficient when the source Pod is independently egress-isolated.

### 9.4 Java 17 implementation

The Java implementation emphasizes enterprise resource management and explicit domain boundaries.

Its principal types include:

- `Pod`
- `ClusterService`
- `NetworkPolicy`
- `NetworkRule`
- `IngressRoute`
- `NetworkEvent`
- `NetworkAudit`
- `PolicyEvaluator`
- `KubernetesNetworkService`

Java records represent immutable configuration and event data.

The service layer manages resource lifecycle transitions and endpoint reconciliation.

The `NetworkAudit` class records connection decisions and lifecycle events.

The policy evaluator uses Java collections and streams to identify applicable policies and matching rules.

The implementation separates:

1. Resource validation.
2. Pod lifecycle.
3. Policy configuration.
4. Connectivity evaluation.
5. Service management.
6. Ingress routing.
7. Auditing and diagnostics.

### 9.5 PostgreSQL implementation

The PostgreSQL implementation represents networking resources as relational entities.

Its schema uses:

- Primary keys.
- Foreign keys.
- Unique constraints.
- Check constraints.
- JSONB selectors.
- INET addresses.
- CIDR networks.
- ENUM types.
- GIN indexes.
- Partial indexes.
- Functions.
- Triggers.
- Views.
- Transactions.

The schema separates resource configuration from observed connection activity.

This distinction is important because a configured Service or NetworkPolicy does not necessarily indicate that the intended network behavior is currently working.

## 10. Database Relationships

The database domain model follows these relationships:

Cluster
  |
  +-- Namespaces
  |     |
  |     +-- Pods
  |     |    |
  |     |    +-- Pod Ports
  |     |    +-- IP Allocations
  |     |
  |     +-- Services
  |     |    |
  |     |    +-- Service Endpoints
  |     |
  |     +-- Network Policies
  |     |    |
  |     |    +-- Policy Directions
  |     |    +-- Policy Rules
  |     |
  |     +-- Ingress Resources
  |          |
  |          +-- Ingress Rules
  |
  +-- Nodes
  |
  +-- Network Connections

Important relationships include:

- One cluster contains multiple namespaces.
- One cluster contains multiple Nodes.
- One namespace contains multiple Pods.
- One Pod exposes multiple container ports.
- One Pod can have multiple historical IP allocation records.
- One Service can select multiple Pods.
- One NetworkPolicy contains multiple policy rules.
- One Ingress resource contains multiple routing rules.
- One network connection records a source, destination, port, protocol, and decision.

The relational design supports both operational queries and historical analysis.

## 11. Database Functions and Views

### `reconcile_service()`

This function rebuilds a Service's endpoint collection.

It selects Pods that:

- Belong to the Service namespace.
- Are in the Running state.
- Match the Service selector.
- Expose the expected target port.
- Use the expected transport protocol.

### `evaluate_network_connection()`

This function evaluates a proposed connection.

It checks:

1. Source Pod availability.
2. Destination Pod availability.
3. Destination container port.
4. Ingress isolation.
5. Egress isolation.
6. Applicable NetworkPolicy rules.

The function returns an Allowed or Denied decision.

The SQL model uses a simplified policy evaluator. It does not implement the complete Kubernetes API semantics for every peer combination, IPBlock, namespace selector, port range, or CNI-specific extension.

### `record_network_connection()`

This function records the evaluated connection and its decision.

Denied connections receive a reason suitable for operational reporting.

### Reporting views

| View | Purpose |
|---|---|
| `v_pod_network_inventory` | Pod address and state inventory |
| `v_service_endpoint_report` | Service endpoint availability |
| `v_network_security_report` | NetworkPolicy coverage |

## 12. Validation and Failure Scenarios

The implementations include checks for common networking failures.

| Failure | Detection mechanism |
|---|---|
| Duplicate Pod | Unique resource identity |
| Duplicate Service | Resource uniqueness |
| Duplicate NetworkPolicy | Policy identity validation |
| Invalid IP address | IPv4 validation |
| Invalid CIDR | CIDR validation |
| IP pool exhaustion | Address allocator |
| Missing Pod | Resource lookup |
| Missing Service | Service lookup |
| Invalid destination port | Port validation |
| Unsupported protocol | Protocol validation |
| Pod not running | Lifecycle validation |
| Missing Service endpoint | Endpoint reconciliation |
| Policy rejection | Ingress and egress evaluation |
| Invalid ingress route | Host and path validation |

A Service with no endpoints is not equivalent to a missing Service.

A running Pod is not necessarily reachable.

A valid IP address is not sufficient to establish connectivity.

A successful DNS lookup does not guarantee that the destination application is listening.

A successful TCP connection does not establish that the application request itself will succeed.

These distinctions are important when diagnosing production incidents.

## 13. Performance Considerations

### IP allocation

The sample implementations use sequential address allocation with uniqueness checks.

The allocation operation is generally efficient for small pools, but a production allocator should avoid unnecessary address-space scans and should support concurrent allocation safely.

The Java implementation uses synchronization around address allocation.

The Python implementation uses a set for allocated addresses.

### Resource selection

Label selection is performed against in-memory collections in the standalone programs.

The PostgreSQL implementation uses JSONB containment and GIN indexes for selector-related queries.

Large Kubernetes environments require efficient selectors, endpoint reconciliation, and incremental state updates.

### Policy evaluation

A naive evaluator scans every applicable policy and rule.

If there are P applicable policies and R total relevant rules, evaluation can approach O(R), excluding resource lookup and selector costs.

Production networking systems can use indexed policy structures, cached decisions, optimized packet-processing paths, and incremental policy updates.

### Service endpoints

Service endpoint reconciliation is modeled by scanning available Pods.

For large clusters, repeatedly scanning every Pod is inefficient.

Kubernetes EndpointSlice controllers provide a scalable mechanism for representing Service backend endpoints.

### Database indexes

The SQL schema includes indexes for:

- Pod namespaces and states.
- Pod labels.
- Node assignments.
- Service selectors.
- Service endpoint readiness.
- NetworkPolicy selectors.
- Connection status.
- Connection source and destination.
- Ingress host and path.

Indexes improve retrieval performance but increase write and storage overhead.

## 14. Security Considerations

Kubernetes networking is part of a broader security architecture.

Important security controls include:

**Network isolation**

Use NetworkPolicies to restrict unnecessary communication between application components.

**Least privilege**

Permit only the source Pods, destination Pods, protocols, and ports required by the application.

**Namespace boundaries**

Use namespace selectors and Pod selectors to establish communication boundaries.

**Encryption**

NetworkPolicy does not encrypt network traffic. Use TLS or other appropriate encryption mechanisms when confidentiality and integrity are required.

**DNS security**

Control DNS access appropriately and monitor unexpected DNS communication.

**Ingress security**

Use TLS termination, appropriate authentication, request filtering, and secure ingress-controller configuration.

**CNI security**

Restrict access to CNI configuration and privileged networking components.

**Control-plane security**

Use Kubernetes RBAC and restrict who can create or modify networking resources.

**Observability**

Maintain network event records and investigate denied connections, unexpected endpoints, and policy changes.

## 15. Important Technical Distinctions

| Concept | Actual responsibility | What it does not replace |
|---|---|---|
| CNI | Pod network attachment and configuration | Service discovery |
| Pod networking | Direct workload connectivity | Application authentication |
| NetworkPolicy | Pod traffic isolation | TLS or application authorization |
| Service | Stable application access | External HTTP routing |
| Ingress | HTTP/HTTPS routing | Pod network attachment |
| Ingress controller | Implements Ingress behavior | Service endpoint management |
| DNS | Name resolution | Network reachability |

These components operate together but are not interchangeable.

## 16. Execution and Testing

### Python

Requirements:

- Python 3.10 or later.
- Standard library only.

Run:

`python kubernetes_networking.py`

Expected behavior:

- Allocates Pod IP addresses.
- Creates three application Pods.
- Configures backend and database policies.
- Creates Services.
- Tests direct communication.
- Executes Service discovery.
- Simulates Ingress routing.
- Reports network diagnostics.
- Runs assertions.

### JavaScript

Requirements:

- Node.js 18 or later.
- Standard library only.

Run:

`node kubernetes_networking.js`

Expected behavior:

- Emits network lifecycle events.
- Creates Pod and Service resources.
- Evaluates network policies.
- Reconciles endpoints.
- Performs asynchronous Service access.
- Simulates Ingress routing.
- Executes health checks.
- Validates endpoint deletion.

### C++17

Requirements:

- C++17-compatible compiler.

Compile:

`g++ -std=c++17 -O2 -Wall -Wextra -pedantic kubernetes_networking.cpp -o kubernetes_networking`

Run:

`./kubernetes_networking`

The program evaluates connectivity, validates policy decisions, performs Service endpoint selection, and produces network diagnostics.

### Java 17

Requirements:

- JDK 17 or later.
- No third-party dependencies.

Compile:

`javac KubernetesNetworking.java`

Run:

`java KubernetesNetworking`

The program executes enterprise-style resource management, policy evaluation, Service access, Ingress routing, and network auditing.

### PostgreSQL

Requirements:

- PostgreSQL 15 or later.
- Database user with schema and object creation privileges.

Execute:

`psql -U postgres -d postgres -f kubernetes_networking.sql`

The SQL script creates the schema, inserts sample resources, reconciles endpoints, evaluates network connections, and generates operational reports.

The sample database operations assume a clean database without conflicting objects in the `k8s_network` schema.

## 17. Testing Matrix

The expected results for the main application scenario are:

| Test | Source | Destination | Port | Expected |
|---|---|---|---:|---|
| 1 | Frontend | Backend | 8080 | Allowed |
| 2 | Frontend | Database | 5432 | Denied |
| 3 | Backend | Database | 5432 | Allowed |
| 4 | Monitoring | Database | 5432 | Denied |
| 5 | Development Frontend | Production Backend | 8080 | Denied |
| 6 | Frontend | Backend | 9999 | Denied |

The implementations demonstrate the first four cases directly. The fifth is included in the SQL sample data, and the sixth represents an invalid or unavailable destination port in the application model.

The results assume the stated policies are the applicable policies and that no other networking mechanism changes the traffic decision.

## 18. Practical Production Implications

A production Kubernetes networking investigation should distinguish between configuration problems, address allocation problems, routing problems, endpoint problems, policy problems, and application failures.

A useful troubleshooting sequence is:

1. Verify that the Pod is running.
2. Inspect its assigned Pod IP.
3. Verify that the Node is ready.
4. Inspect the CNI plugin and its health.
5. Verify destination application ports.
6. Check Service selectors.
7. Inspect EndpointSlices.
8. Verify cluster DNS resolution.
9. Inspect NetworkPolicies in both namespaces.
10. Check ingress-controller health and routing configuration.
11. Examine routing, firewall, and packet-processing behavior.
12. Review application and network logs.

The sample implementations provide a software-level model of these operations. They are educational network simulations rather than substitutes for a Kubernetes cluster, an operational CNI plugin, or a production packet inspection system.
