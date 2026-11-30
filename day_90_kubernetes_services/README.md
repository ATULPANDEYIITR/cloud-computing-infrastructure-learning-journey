# Kubernetes Services: ClusterIP, NodePort, LoadBalancer, Service Discovery and DNS

## 1. Technical Scope

Kubernetes Services provide stable network identities for applications running in dynamically changing Pods.

Pods are temporary workload instances. Their IP addresses can change when they are recreated, rescheduled, or scaled. A Service provides a stable virtual IP address and a consistent access point for a selected group of Pods.

A Service separates application discovery from individual Pod addressing.

The implementations in this project demonstrate:

- Kubernetes Service resource modeling.
- ClusterIP networking.
- NodePort networking.
- LoadBalancer networking.
- Label-based Pod selection.
- Endpoint management and readiness.
- Internal service discovery.
- Kubernetes DNS naming.
- Connection routing and failure handling.
- Relational modeling of networking resources.

The five source implementations provide different engineering perspectives: workflow simulation, asynchronous event-driven networking, deterministic routing, enterprise domain modeling, and relational database management.

## 2. Kubernetes Networking Architecture

The principal networking objects are:

| Object | Responsibility |
|---|---|
| Cluster | Provides the Kubernetes networking environment |
| Namespace | Separates resource names and workloads |
| Node | Hosts Kubernetes workloads |
| Pod | Runs one or more application containers |
| Pod IP | Identifies a workload network endpoint |
| Label | Identifies and categorizes Kubernetes objects |
| Selector | Identifies Pods belonging to a Service |
| Service | Provides a stable application access point |
| Endpoint | Represents a selected backend Pod |
| DNS record | Associates a hostname with a network address |
| Service port | Defines the port exposed by a Service |
| Target port | Identifies the backend application port |
| NodePort | Exposes a Service through a port on cluster nodes |
| External IP | Provides externally reachable Service addressing |

### 2.1 Application traffic flow

A typical internal application connection follows this structure:

Client Pod
→ Service DNS lookup
→ ClusterIP
→ Service routing
→ Ready endpoint
→ Backend Pod
→ Application container

An external connection through a LoadBalancer follows:

External Client
→ External Load Balancer
→ Kubernetes Service
→ NodePort or implementation-specific backend
→ Ready Pod endpoint
→ Application

The actual routing implementation depends on the Kubernetes networking environment, kube-proxy mode, CNI implementation, and cloud provider integration.

## 3. Kubernetes Service Types

### 3.1 ClusterIP

<text></text>

ClusterIP is the default Kubernetes Service type.

It allocates a virtual IP address from the cluster Service CIDR.

The Service is normally accessible from within the cluster, subject to network policies and routing configuration.

Example:

- Service: `api-internal`
- Namespace: `production`
- ClusterIP: `10.96.0.10`
- Service port: `80`
- Target port: `8080`

Traffic flow:

Client Pod
→ 10.96.0.10:80
→ Service routing
→ 10.244.1.10:8080

Important characteristics:

- Provides a stable virtual IP.
- Supports label-based backend selection.
- Supports internal application communication.
- Does not normally provide direct external access.
- Supports TCP, UDP, and SCTP where supported by the cluster.

ClusterIP is appropriate for internal APIs, databases, microservices, and application components.

### 3.2 NodePort

NodePort exposes a Service on a static port across eligible Kubernetes nodes.

The standard default NodePort allocation range is `30000-32767`, although the cluster administrator can configure a different range.

Example:

| Property | Value |
|---|---|
| Service | frontend-public |
| Service type | NodePort |
| Node address | 192.168.1.10 |
| NodePort | 30080 |
| Service port | 80 |
| Target port | 3000 |

Traffic flow:

External Client
→ 192.168.1.10:30080
→ NodePort
→ Service
→ Backend Pod:3000

Important characteristics:

- Exposes a Service through node addresses.
- Uses a configured NodePort.
- Can forward traffic to eligible backend Pods.
- Can expose a Service across multiple nodes.
- Requires appropriate firewall and network access configuration.

NodePort is useful for controlled external access, testing, and environments without automatic cloud LoadBalancer integration.

It is not equivalent to a dedicated external load balancer.

### 3.3 LoadBalancer

LoadBalancer exposes a Service through an external load-balancing implementation.

In supported cloud environments, Kubernetes integrates with the infrastructure provider to provision an external load balancer.

Example:

| Property | Value |
|---|---|
| Service | api-external |
| Type | LoadBalancer |
| External IP | 203.0.113.10 |
| Service port | 443 |
| Target port | 8080 |

Traffic flow:

External Client
→ External Load Balancer
→ Kubernetes Service
→ Backend Pod

Important characteristics:

- Provides an external access point.
- Depends on cloud provider integration or another load-balancer implementation.
- Can provision an external IP or hostname.
- Supports health-aware backend routing when configured by the implementation.
- Can use NodePort-based or direct-to-Pod backend mechanisms.

An external IP is not automatically allocated by every Kubernetes installation. Bare-metal clusters generally require an appropriate external load-balancer implementation.

The example addresses in this project are synthetic documentation addresses.

## 4. Comparison of Service Types

| Characteristic | ClusterIP | NodePort | LoadBalancer |
|---|---|---|---|
| Default Service type | Yes | No | No |
| Stable cluster IP | Yes | Yes | Yes |
| External access | Not normally | Through node address | Through external load balancer |
| NodePort allocation | No | Yes | Commonly |
| External infrastructure | No | No | Usually |
| Internal service discovery | Yes | Yes | Yes |
| Typical application | Internal API | Testing or controlled exposure | Public application |

These types represent different exposure models. They are not separate mechanisms for selecting backend Pods. Label selectors and endpoint management remain central to all three.

## 5. Labels, Selectors and Endpoint Management

### 5.1 Pod labels

Labels are key-value metadata attached to Kubernetes objects.

Example:

| Label key | Value |
|---|---|
| app | api |
| tier | backend |
| environment | production |

A Pod can have multiple labels.

Labels do not independently provide network access. They provide the metadata used by selectors and other Kubernetes controllers.

### 5.2 Service selectors

A Service selector identifies the Pods that should receive its traffic.

Example:

`app=api`

If three Pods have this label, the Service can select all three, provided they are in the appropriate namespace and satisfy the relevant readiness and endpoint conditions.

Multiple selector requirements operate as logical AND conditions.

For example:

`app=api`

`tier=backend`

Both requirements must match.

### 5.3 EndpointSlice and endpoints

Kubernetes maintains backend endpoint information for Services.

EndpointSlices provide a scalable representation of network endpoints and their associated conditions.

Important endpoint conditions include:

- Ready
- Serving
- Terminating

A Pod that is not ready should not normally receive regular Service traffic.

EndpointSlices are the modern scalable mechanism for representing Service backends. The simplified Python, JavaScript, C++, Java, and SQL implementations use endpoint collections to demonstrate the underlying selection and reconciliation concepts.

### 5.4 Endpoint reconciliation

Reconciliation means comparing the desired state of a resource with the observed state and updating the resource accordingly.

The implemented workflow is:

1. Read the Service selector.
2. Find Pods in the same namespace.
3. Compare Pod labels with selector requirements.
4. Exclude Pods that are not ready.
5. Update the endpoint collection.
6. Determine whether the Service has healthy backends.
7. Make connection attempts using the available endpoints.

The endpoint collection is derived state. It should be updated when Pods are created, deleted, rescheduled, or change readiness.

## 6. Kubernetes Service Discovery

Service discovery allows applications to find other applications without maintaining individual Pod IP addresses.

Kubernetes supports service discovery through DNS and environment variables.

DNS is the preferred general-purpose mechanism for discovering Services.

### 6.1 DNS naming structure

The standard Service DNS format is:

`<service-name>.<namespace>.svc.<cluster-domain>`

Example:

`api-internal.production.svc.cluster.local`

Components:

| Component | Meaning |
|---|---|
| api-internal | Service name |
| production | Namespace |
| svc | Service DNS subdomain |
| cluster.local | Cluster DNS domain |

The cluster DNS domain is configurable.

### 6.2 DNS resolution

An application can access another Service using its DNS name rather than its ClusterIP.

For example:

`api-internal.production.svc.cluster.local`

The DNS lookup returns the Service's virtual IP for a normal ClusterIP-backed Service.

Applications in the same namespace can commonly use the shorter Service name:

`api-internal`

Applications in another namespace should use an appropriate namespace-qualified name.

### 6.3 Headless Services

A headless Service is configured with:

`clusterIP: None`

Unlike a normal ClusterIP Service, it does not allocate a normal virtual Service IP.

DNS can return individual backend Pod addresses.

Headless Services are useful for:

- Stateful applications.
- Database clusters.
- Distributed systems.
- Direct endpoint discovery.
- StatefulSet network identity.

The five source implementations focus on ordinary ClusterIP-backed Services. Headless Service DNS behavior is not implemented.

### 6.4 CoreDNS

CoreDNS is the standard DNS server commonly deployed in Kubernetes clusters.

Its responsibilities include:

- Resolving Kubernetes Service names.
- Supporting namespace-qualified names.
- Resolving cluster-local DNS records.
- Handling configured upstream DNS forwarding.
- Supporting Kubernetes DNS discovery integration.

The SQL implementation provides a simplified DNS record registry. It does not implement a DNS server or the complete CoreDNS protocol.

## 7. Service Ports and Port Mapping

Three port concepts must remain distinct.

| Port | Purpose |
|---|---|
| Service port | Port exposed by the Service |
| Target port | Backend application port |
| NodePort | Port exposed on Kubernetes nodes |

Example:

Service port: `80`

Target port: `8080`

NodePort: `30080`

Traffic flow:

Client
→ NodePort 30080
→ Service port 80
→ Pod target port 8080

The target port can differ from the Service port.

The target port identifies the destination port on the backend application. Kubernetes also supports named target ports.

The implementations validate port ranges and prevent invalid NodePort configurations.

## 8. Implementation Architecture

### 8.1 Python: Repository-style workflow simulation

The Python implementation models the networking lifecycle through domain classes.

Principal components:

| Component | Responsibility |
|---|---|
| Pod | Stores Pod metadata, labels, ports and readiness |
| ServicePort | Represents Service and target port configuration |
| Service | Stores exposure type and endpoint information |
| IPAllocator | Allocates and releases virtual IP addresses |
| DNSRegistry | Registers and resolves Service hostnames |
| KubernetesCluster | Coordinates resources and routing |

The `KubernetesCluster` class performs:

- Pod registration.
- Service creation.
- Label matching.
- Endpoint reconciliation.
- Readiness updates.
- ClusterIP connections.
- NodePort connections.
- LoadBalancer forwarding.
- Service deletion.

The `run_tests()` function validates expected behavior, including empty endpoint conditions and invalid NodePort configurations.

The implementation uses dictionaries and sets for efficient resource lookup and endpoint membership.

Average dictionary lookup is approximately O(1), while endpoint selection depends on the number of available endpoints.

The demonstration uses random endpoint selection. A production implementation would normally rely on Kubernetes networking components rather than application-side endpoint selection.

### 8.2 JavaScript: Event-driven networking model

The JavaScript implementation uses Node.js standard-library capabilities.

Principal components:

- `EventEmitter`
- `Map`
- `Set`
- `Promise`
- `async` and `await`
- Custom error classes

The cluster emits events when:

- A Pod is added.
- A Pod changes readiness.
- A Service is created.
- Service endpoints change.
- A connection is established.
- A Service is deleted.

This event-driven architecture separates state changes from the processes that observe them.

The implementation uses deterministic round-robin endpoint selection.

It also demonstrates asynchronous connection interfaces and validation of application target ports.

The asynchronous operations are simulated. They do not establish actual network sockets or communicate with a Kubernetes API server.

### 8.3 C++17: Deterministic routing engine

The C++ implementation uses explicit domain structures and STL containers.

Important design choices:

- `enum class` models Service types and states.
- `struct` represents Pods, Services and ports.
- `std::map` stores ordered labels and port mappings.
- `std::set` maintains unique endpoints.
- `std::unordered_map` provides resource lookup.
- `std::optional` distinguishes absent NodePort values.
- Custom exceptions represent networking failures.

The endpoint selector uses deterministic round-robin routing over an ordered endpoint collection.

This provides reproducible behavior during testing.

The implementation also demonstrates resource cleanup, port conflict detection, endpoint availability checks, and explicit failure handling.

### 8.4 Java 17: Enterprise networking model

The Java implementation emphasizes domain modeling, immutable configuration, and service coordination.

Its major components include:

- `Pod`
- `Service`
- `ServicePort`
- `IPAllocator`
- `DNSRegistry`
- `KubernetesCluster`
- `ConnectionResult`

Java records represent immutable connection results and Service port configurations.

Immutable collections prevent accidental modification of labels, port definitions, and selector configurations.

Concurrent collections support safe access to shared resource registries, while synchronized endpoint updates protect the mutable endpoint collection.

The model is a simplified concurrency-aware simulator, not a fully transactional Kubernetes controller.

## 9. PostgreSQL Database Architecture

The PostgreSQL implementation provides a relational representation of the Kubernetes networking model.

The database uses the `kubernetes_lab` schema.

### 9.1 Main tables

| Table | Purpose |
|---|---|
| clusters | Cluster configuration |
| namespaces | Namespace isolation |
| nodes | Worker-node information |
| pods | Workload instances |
| pod_labels | Pod metadata |
| services | Service resources |
| service_ports | Port configuration |
| service_selectors | Label-selection requirements |
| service_endpoints | Backend endpoint associations |
| dns_records | Service DNS information |
| network_policies | Network access policy metadata |
| network_policy_rules | Network policy rule definitions |

### 9.2 Referential integrity

Foreign keys maintain relationships between clusters, namespaces, nodes, Pods, Services, and endpoints.

Cascading deletion is used where child records should not outlive their parent resource.

Unique constraints prevent duplicate resource names within the relevant scope.

Check constraints validate:

- Port ranges.
- NodePort ranges.
- Service exposure configuration.
- IP address families.
- Session affinity values.
- DNS record types.
- JSON selector structure.

### 9.3 Endpoint reconciliation function

The `reconcile_service()` function:

1. Locks the Service record.
2. Removes endpoints that no longer satisfy eligibility.
3. Finds Pods matching all Service selector labels.
4. Excludes unready or non-running Pods.
5. Registers eligible endpoints.
6. Updates the Service state.

The function uses SQL operations and indexes to support relational endpoint management.

### 9.4 DNS registration

The `register_service_dns()` trigger creates a DNS record when a Service is inserted or its ClusterIP changes.

The generated hostname follows:

`service.namespace.svc.cluster.local`

The `resolve_service_dns()` function retrieves the corresponding IP address.

The database represents DNS metadata rather than implementing DNS packet processing.

### 9.5 Connectivity eligibility

The `check_service_connectivity()` function checks:

- Whether the Service exists.
- Whether the requested Service port is exposed.
- Whether healthy endpoints exist.

It returns an eligibility result, an explanatory reason, and the number of ready endpoints.

This separates configuration validation from actual network connection establishment.

### 9.6 Transactions

The script demonstrates:

- Transaction boundaries.
- Savepoints.
- Transactional deletion.
- Rollback to a savepoint.
- Referential integrity.

The failure scenario temporarily changes Pod readiness and reconciles the affected Services before restoring the original state.

## 10. Failure Scenarios and Operational Considerations

| Failure | Effect | Appropriate response |
|---|---|---|
| No matching Pods | No backend endpoints | Verify labels and selectors |
| Pod not ready | Pod excluded from normal traffic | Investigate readiness probes |
| Pod terminated | Endpoint removed | Allow controller reconciliation |
| Incorrect target port | Backend connection fails | Verify container listening port |
| NodePort conflict | Service configuration rejected | Select an available port |
| DNS lookup failure | Application cannot resolve Service | Inspect CoreDNS and DNS configuration |
| External IP unavailable | LoadBalancer remains pending | Check infrastructure integration |
| NetworkPolicy restriction | Traffic may be denied | Inspect ingress and egress policies |
| Firewall restriction | External access may fail | Verify network rules |
| Wrong namespace | Service discovery may fail | Use namespace-qualified DNS |

A Service being in the Active state does not guarantee that an application request will succeed. Network routing, application availability, policy enforcement, and transport connectivity must also be considered.

## 11. Security Considerations

Kubernetes Service exposure must be designed according to application access requirements.

Important controls include:

- Avoid exposing internal services unnecessarily.
- Restrict external traffic using appropriate network controls.
- Apply ingress and egress NetworkPolicies.
- Use appropriate authentication and authorization at the application layer.
- Apply TLS for sensitive communication.
- Restrict node firewall access to NodePort ranges.
- Use least-privilege access for Kubernetes API operations.
- Protect cloud load-balancer configuration.
- Monitor unexpected Service creation and exposure changes.

A ClusterIP Service is not an authorization mechanism. Internal network reachability does not imply that an application request should be trusted.

Similarly, a NetworkPolicy is effective only when supported and enforced by the cluster networking implementation.

## 12. Performance and Scalability

Service networking performance depends on the number of workloads, endpoints, connections, and network rules.

Important considerations include:

**Endpoint scalability:** EndpointSlices support large backend populations more efficiently than relying on a single large Endpoints object.

**DNS caching:** Appropriate DNS caching reduces repeated DNS queries, subject to record changes and TTL behavior.

**Connection tracking:** Stateful connection tracking affects network performance and resource consumption.

**Load distribution:** Traffic distribution depends on the configured dataplane and load-balancing implementation.

**Readiness:** Accurate readiness probes reduce the risk of forwarding traffic to unavailable applications.

**Service reconciliation:** Efficient selector matching and endpoint updates reduce unnecessary control-plane processing.

The Python and JavaScript implementations use hash-based resource lookup. C++ uses a mixture of ordered and hash-based containers. PostgreSQL uses indexes on namespace, labels, Service relationships, and endpoint conditions.

## 13. Running the Five Implementations

### Python

Requirements:

- Python 3.10 or later.

Run:

`python kubernetes_services.py`

The program creates a sample cluster, registers three Service types, resolves DNS, simulates connections, changes readiness, and runs assertions.

### JavaScript

Requirements:

- Node.js 18 or later.

Run:

`node kubernetes_services.js`

The program demonstrates event-driven resource changes and asynchronous connection operations.

### C++17

Requirements:

- C++17-compatible compiler.

Compile:

`g++ -std=c++17 -O2 -Wall -Wextra -pedantic kubernetes_services.cpp -o kubernetes_services`

Run:

`./kubernetes_services`

On Windows:

`kubernetes_services.exe`

### Java 17

Requirements:

- JDK 17 or later.

Compile:

`javac KubernetesServices.java`

Run:

`java KubernetesServices`

### PostgreSQL

Requirements:

- PostgreSQL 14 or later.

Execute the SQL script using a PostgreSQL client connected to the intended database.

For example:

`psql -U postgres -d postgres -f kubernetes_services.sql`

The script creates its own `kubernetes_lab` schema.

The database user requires permission to create schemas, types, tables, functions, and triggers.

## 14. Limitations of the Simulation

The implementations model core Kubernetes networking concepts but are not replacements for a real Kubernetes control plane or networking dataplane.

The following functionality is not fully implemented:

- Kubernetes API server communication.
- kube-proxy iptables and IPVS behavior.
- eBPF-based networking.
- Actual TCP and UDP socket forwarding.
- Real cloud load-balancer provisioning.
- EndpointSlice controller behavior.
- Headless Service DNS.
- ExternalName Services.
- Ingress controllers.
- Gateway API.
- IPv6 dual-stack networking.
- Full Kubernetes NetworkPolicy evaluation.
- Session affinity and connection tracking.
- Real DNS protocol and CoreDNS integration.
- Kubernetes resource watches and reconciliation loops.

The PostgreSQL model also represents a simplified networking inventory. It does not implement every Kubernetes API validation rule or controller behavior.

These limitations distinguish an educational networking simulator from an operational Kubernetes installation.

## 15. Key Technical Distinctions

| Concept | Meaning |
|---|---|
| Pod IP | Address assigned to an individual Pod |
| ClusterIP | Stable virtual address assigned to a Service |
| NodePort | Port exposed on Kubernetes nodes |
| External IP | Address provided through an external exposure mechanism |
| Service selector | Criteria for selecting backend Pods |
| Endpoint | Selected backend network destination |
| Service discovery | Process of locating an application Service |
| DNS | Mechanism for resolving Service names |
| Target port | Destination application port |
| Readiness | Whether a workload is eligible to receive normal traffic |
| Reconciliation | Process of aligning observed resources with desired state |

The central architectural principle is that applications should generally communicate through stable Service identities rather than depending directly on temporary Pod addresses.
