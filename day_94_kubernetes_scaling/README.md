# Kubernetes Scaling and Resource Management

## 1. Technical Scope

This project implements four distinct Kubernetes resource-management mechanisms:

1. Horizontal Pod Autoscaler (HPA)
2. Vertical Pod Autoscaler (VPA)
3. Cluster Autoscaler (CA)
4. Container resource requests and limits

The implementations model application scaling, resource optimization, node provisioning, workload scheduling, and runtime resource enforcement.

| Mechanism | Primary responsibility | Changes |
|---|---|---|
| HPA | Adjust workload replica count | Number of Pods |
| VPA | Recommend or adjust container resources | CPU and memory requests |
| Cluster Autoscaler | Adjust cluster capacity | Number of worker nodes |
| Resource requests | Declare scheduling requirements | Reserved scheduling capacity |
| Resource limits | Restrict container consumption | Runtime resource ceiling |

These mechanisms operate at different levels of the Kubernetes architecture. They should not be treated as interchangeable scaling techniques.

## 2. Kubernetes Resource Architecture

A Kubernetes cluster contains a control plane and worker nodes.

The control plane manages cluster state, scheduling decisions, workload controllers, and API operations. Worker nodes provide the compute and memory resources required by application Pods.

A simplified architecture is:

Kubernetes Cluster
|
+-- Control Plane
|   |
|   +-- API Server
|   +-- Scheduler
|   +-- Controller Manager
|   +-- Metrics Integration
|
+-- Worker Nodes
|   |
|   +-- Kubelet
|   +-- Container Runtime
|   +-- Application Pods
|
+-- Autoscaling Controllers
    |
    +-- HPA
    +-- VPA
    +-- Cluster Autoscaler

A Deployment manages a desired number of Pod replicas. The scheduler assigns eligible Pods to worker nodes according to resource availability and scheduling constraints.

Autoscaling controllers continuously compare observed cluster conditions with configured policies.

## 3. Horizontal Pod Autoscaler

### 3.1 Definition

The Horizontal Pod Autoscaler adjusts the number of replicas belonging to a workload.

It is useful when application demand changes over time and additional application instances can process requests concurrently.

For example, an API service may operate with three replicas during normal traffic and require additional replicas during a traffic increase.

HPA changes workload capacity without directly increasing the CPU or memory allocation of individual containers.

### 3.2 Replica Calculation

A simplified HPA calculation is:

desired replicas = ceil(
    current replicas × current utilization / target utilization
)

Example:

| Parameter | Value |
|---|---:|
| Current replicas | 3 |
| Current CPU utilization | 90% |
| Target CPU utilization | 60% |
| Calculated replicas | 5 |

Calculation:

desired = ceil(3 × 90 / 60)

desired = 5

The recommended replica count is subsequently restricted by the configured minimum and maximum replica boundaries.

When multiple metrics are configured, Kubernetes HPA generally selects the largest valid replica recommendation.

For example:

| Metric | Current utilization | Target | Recommendation |
|---|---:|---:|---:|
| CPU | 90% | 60% | 5 |
| Memory | 80% | 75% | 4 |

The resulting recommendation is five replicas.

### 3.3 Metric Requirements

CPU utilization-based HPA depends on CPU resource requests because utilization is calculated relative to requested CPU.

If CPU requests are missing, the corresponding utilization metric cannot be calculated normally.

Typical metric sources include:

- Metrics Server for resource metrics.
- Custom metrics adapters for application-specific metrics.
- External metrics integrations for metrics originating outside the cluster.

HPA can use multiple metrics, including CPU, memory, custom metrics, and external metrics.

### 3.4 Scaling Stabilization

Rapid scaling decisions can cause unnecessary workload changes.

HPA supports behavior policies for:

- Scale-up velocity.
- Scale-down velocity.
- Stabilization windows.
- Scaling policies based on Pod or percentage changes.

A stabilization window helps prevent temporary metric fluctuations from causing excessive scaling activity.

The Python and Java implementations calculate recommendations without simulating Kubernetes stabilization history. The SQL model stores a stabilization-window configuration. The JavaScript implementation demonstrates reconciliation events.

## 4. Vertical Pod Autoscaler

### 4.1 Definition

The Vertical Pod Autoscaler evaluates container resource consumption and recommends appropriate CPU and memory requests.

Unlike HPA, VPA focuses on the resource allocation of individual Pods rather than increasing the number of replicas.

For example, a container initially configured with:

| Resource | Initial request |
|---|---:|
| CPU | 250m |
| Memory | 256Mi |

may demonstrate substantially higher resource consumption.

A VPA recommendation may increase these values to provide sufficient scheduling capacity.

### 4.2 Recommendation Calculation

The implementations use a simplified safety-factor model:

recommended resource = observed resource usage × safety factor

Example:

Observed CPU = 450m

Observed memory = 700Mi

Safety factor = 1.20

Recommended CPU = 540m

Recommended memory = 840Mi

The recommendation is restricted by administrator-defined minimum and maximum values.

Actual Kubernetes VPA recommendations are more sophisticated. They can consider historical usage, percentile-based resource recommendations, container-specific policies, and recommendation bounds.

### 4.3 VPA Update Modes

| Mode | Behavior |
|---|---|
| Off | Recommendations are produced without automatic updates |
| Initial | Resources are applied when Pods are created |
| Recreate | Pods may be restarted to apply changed resource settings |
| InPlaceOrRecreate | Supports in-place resource changes where available, with recreation as necessary |
| Auto | Legacy compatibility mode; behavior depends on the installed VPA version |

VPA deployment and update capabilities depend on the installed VPA implementation and Kubernetes version.

### 4.4 HPA and VPA Interaction

HPA and VPA can create resource-management conflicts when both independently adjust CPU requests and HPA uses CPU utilization relative to those requests.

For example:

- VPA increases CPU requests.
- CPU utilization percentage decreases.
- HPA calculates a smaller replica recommendation.
- Application capacity may change unexpectedly.

A deployment using both mechanisms should define separate responsibilities.

Possible approaches include:

- HPA based on external or custom demand metrics.
- VPA in recommendation-only mode.
- HPA using CPU while VPA adjusts memory only, where supported by the configuration.
- Separate workloads for independently managed scaling requirements.

## 5. Cluster Autoscaler

### 5.1 Definition

Cluster Autoscaler changes the number of worker nodes according to workload scheduling requirements and node utilization conditions.

HPA may create additional Pods, but those Pods still require available node capacity.

When the scheduler cannot place Pods because of insufficient resources, Cluster Autoscaler may request additional nodes from the underlying infrastructure provider.

### 5.2 Scale-Up Workflow

The general workflow is:

1. HPA increases the desired replica count.
2. Kubernetes creates additional Pods.
3. The scheduler evaluates available worker-node capacity.
4. Some Pods may remain Pending.
5. Cluster Autoscaler evaluates whether additional nodes can accommodate those Pods.
6. A suitable node group is expanded.
7. The new node joins the cluster.
8. The scheduler assigns eligible Pods to available capacity.

A pending Pod does not automatically imply that Cluster Autoscaler can solve the scheduling problem.

Scale-up can fail because of:

- Node-group maximum limits.
- Insufficient infrastructure quota.
- Unavailable instance capacity.
- Node affinity restrictions.
- Taints and tolerations.
- Persistent-volume topology.
- Incompatible node resource configurations.

### 5.3 Scale-Down

Cluster Autoscaler can remove underutilized nodes when workloads can be safely relocated.

Important considerations include:

- PodDisruptionBudgets.
- Local storage.
- DaemonSets.
- Node affinity.
- Taints and tolerations.
- Minimum node-group size.
- Eviction constraints.
- Scale-down delay.

The C++ and Python simulations demonstrate node removal only for empty nodes. They do not implement Kubernetes eviction or workload rescheduling.

## 6. Resource Requests and Limits

### 6.1 Resource Requests

A resource request describes the minimum resource allocation used by the scheduler when evaluating Pod placement.

For example:

CPU request = 250m

Memory request = 256Mi

The scheduler uses these declarations to determine whether a node has sufficient allocatable capacity.

A node can have substantial unused physical resources but still reject a Pod if its declared resource requests cannot fit within the node's remaining allocatable resources.

### 6.2 CPU Limits

CPU limits restrict the amount of CPU time available to a container.

CPU is a compressible resource.

When a container attempts to consume CPU beyond its configured limit, CPU throttling can occur.

This does not normally terminate the container.

### 6.3 Memory Limits

Memory is generally treated as a non-compressible resource.

When a container exceeds its memory limit, the container may be terminated by the kernel through an out-of-memory event.

Kubernetes reports the corresponding container termination reason as `OOMKilled` in relevant cases.

### 6.4 Requests Versus Limits

| Property | CPU request | CPU limit | Memory request | Memory limit |
|---|---|---|---|---|
| Purpose | Scheduling | Runtime restriction | Scheduling | Runtime restriction |
| Main effect | Capacity reservation | CPU throttling boundary | Capacity reservation | Memory enforcement boundary |
| Exceeding value | Not applicable | Throttling | Not applicable | Possible OOM termination |
| Used by scheduler | Yes | No, directly | Yes | No, directly |

The implementations validate that resource requests do not exceed resource limits.

## 7. Python Implementation

### 7.1 Architecture

The Python program provides an object-oriented simulation of Kubernetes scaling.

Its main components are:

| Class | Responsibility |
|---|---|
| ResourceVector | Represents CPU and memory quantities |
| ResourceConfiguration | Validates requests and limits |
| Pod | Tracks runtime resource usage and state |
| Node | Calculates allocatable capacity |
| HorizontalPodAutoscaler | Calculates replica recommendations |
| VerticalPodAutoscaler | Calculates resource recommendations |
| ClusterAutoscaler | Provisions simulated nodes |
| KubernetesCluster | Coordinates scheduling and reporting |

### 7.2 Important Mechanisms

`ResourceVector` uses immutable resource values.

The `fits()` method checks whether a resource request can fit within a specified capacity.

`HorizontalPodAutoscaler.calculate_replicas()` calculates replica recommendations using CPU and optional memory metrics.

`VerticalPodAutoscaler.recommend()` calculates bounded resource recommendations using observed consumption and a safety factor.

`ClusterAutoscaler.scale_for_pending()` provisions additional simulated nodes until pending Pods are scheduled or the maximum node count is reached.

### 7.3 Validation

The Python implementation checks:

- Positive CPU and memory requests.
- Valid replica boundaries.
- Valid utilization targets.
- Resource requests not exceeding limits.
- Valid observed metrics.
- Node scheduling capacity.
- Maximum cluster size.
- Runtime memory-limit violations.

The final assertions verify the main scaling calculations.

## 8. JavaScript Implementation

### 8.1 Architecture

The JavaScript implementation uses Node.js capabilities to model event-driven scaling.

It separates policy evaluation from asynchronous reconciliation.

| Component | Responsibility |
|---|---|
| Resource | Immutable resource quantities |
| HPA | Multi-metric replica evaluation |
| VPA | Bounded resource recommendation |
| Pod | Runtime resource state |
| Node | Workload scheduling |
| ClusterAutoscaler | Worker-node provisioning |
| KubernetesScalingController | Asynchronous reconciliation |

### 8.2 Event-Driven Architecture

The controller extends Node.js `EventEmitter`.

It publishes:

- `replicasChanged`
- `reconciled`

These events allow other application components to react to scaling decisions without tightly coupling themselves to the controller.

### 8.3 Asynchronous Processing

The `collectMetrics()` method accepts an asynchronous metric provider.

The reconciliation process:

1. Retrieves metrics.
2. Validates the metric response.
3. Calculates the HPA recommendation.
4. Updates the desired replica state.
5. Creates the workload.
6. Requests node scheduling.
7. Emits reconciliation events.

The controller prevents overlapping reconciliation operations through a state flag and releases that flag in a `finally` block.

This is a simplified in-process concurrency model, not a distributed Kubernetes controller implementation.

## 9. C++17 Implementation

### 9.1 Architecture

The C++ program emphasizes resource efficiency and explicit domain modeling.

| Component | Responsibility |
|---|---|
| Resources | CPU and memory representation |
| ResourcePolicy | Request and limit validation |
| Pod | Runtime resource state |
| HPA | Replica calculation |
| VPA | Resource recommendation |
| Node | Scheduling and capacity tracking |
| ClusterAutoscaler | Node provisioning and scale-down |

### 9.2 Design Decisions

The implementation uses:

- `struct` for resource quantities.
- `enum class` for Pod states.
- `vector` for node and Pod collections.
- `find_if` for empty-node identification.
- `clamp` for bounded scaling recommendations.
- Exceptions for invalid resource configurations.

Node resource allocation is calculated using declared Pod requests rather than observed usage.

This distinction reflects the scheduling model used by Kubernetes.

The implementation also separates CPU throttling detection from memory OOM detection.

## 10. Java 17 Implementation

### 10.1 Enterprise Architecture

The Java implementation separates domain objects, policies, and services.

Its architecture includes:

| Component | Responsibility |
|---|---|
| Resource | Immutable resource quantities |
| ResourcePolicy | Resource admission validation |
| MetricSnapshot | Validated monitoring data |
| Pod | Pod lifecycle state |
| ScalingPolicy | Common policy interface |
| HorizontalPodAutoscaler | Horizontal scaling |
| VerticalPodAutoscaler | Vertical recommendations |
| Node | Scheduling |
| ClusterAutoscaler | Node provisioning |
| ScalingService | Coordination of scaling services |

### 10.2 Domain Modeling

Java records represent immutable values such as resources, metrics, and scaling decisions.

The `ScalingPolicy` interface separates the scaling algorithm from the service that invokes it.

`ScalingService` coordinates HPA recommendations, VPA recommendations, and workload scheduling.

### 10.3 State Transitions

The Pod state model includes:

- `PENDING`
- `RUNNING`
- `UNSCHEDULABLE`
- `OOM_KILLED`

These states distinguish scheduling failures from runtime resource failures.

A Pod can be unschedulable because no eligible node has sufficient capacity. An OOM-killed Pod represents a different failure involving memory enforcement.

## 11. PostgreSQL Implementation

### 11.1 Relational Model

The PostgreSQL script provides a relational model for Kubernetes scaling operations.

| Table | Purpose |
|---|---|
| clusters | Cluster identity and environment |
| nodes | Worker-node capacity |
| deployments | Application workload configuration |
| pods | Pod allocation and runtime state |
| hpa_policies | Horizontal scaling policies |
| vpa_policies | Vertical scaling policies |
| cluster_autoscaler_policies | Node-count boundaries |
| metrics_snapshots | Historical utilization metrics |
| vpa_recommendations | Resource recommendations |
| scaling_events | Scaling decisions and outcomes |

### 11.2 Referential Integrity

Primary keys uniquely identify records.

Foreign keys maintain relationships between clusters, nodes, deployments, and Pods.

Unique constraints prevent duplicate cluster names, node names within a cluster, and deployment identities within a namespace.

Check constraints enforce resource and replica boundaries.

### 11.3 Database Functions

`calculate_hpa_replicas()` evaluates the latest available deployment metrics and calculates the desired replica count.

`calculate_vpa_recommendation()` calculates bounded CPU and memory recommendations.

`validate_pod_resources()` enforces resource configuration rules through a trigger.

`validate_pod_node()` checks cluster membership, node readiness, and available allocatable capacity.

### 11.4 Transactional Scaling

The `process_hpa()` procedure:

1. Locks the deployment record.
2. Reads the current replica count.
3. Evaluates the HPA policy.
4. Creates a scaling event.
5. Updates the deployment.
6. Records the applied event state.

The transaction ensures that the procedure's database changes can be committed or rolled back together.

The database model records decisions and simulated scheduling state. It does not directly communicate with the Kubernetes API.

### 11.5 Reporting

The SQL implementation provides:

- Deployment scaling status.
- Cluster capacity reporting.
- Pod resource-limit evaluation.
- Node allocation reports.
- HPA eligibility calculations.
- Pending Pod retrieval.
- VPA recommendation history.
- Scaling event history.
- Resource usage compared with declared limits.

## 12. Scaling Workflow

A typical application scaling workflow connects all four mechanisms.

Application workload
|
v
Metrics collection
|
v
HPA evaluates demand
|
v
Desired Pod replica count changes
|
v
Scheduler evaluates Pod requests
|
+-- Sufficient capacity
|   |
|   v
|   Pod scheduled
|
+-- Insufficient capacity
    |
    v
    Pod remains Pending
    |
    v
    Cluster Autoscaler evaluates capacity
    |
    +-- Suitable node available
    |   |
    |   v
    |   New node provisioned
    |
    +-- No feasible node
        |
        v
        Pod remains Pending

VPA operates alongside this workflow by evaluating individual container resource consumption and recommending updated requests.

Resource limits continue to constrain runtime consumption.

## 13. Practical Scaling Scenario

Consider an API deployment with the following configuration:

| Parameter | Configuration |
|---|---:|
| Initial replicas | 3 |
| Minimum replicas | 2 |
| Maximum replicas | 10 |
| CPU request per Pod | 250m |
| CPU limit per Pod | 1000m |
| Memory request per Pod | 256Mi |
| Memory limit per Pod | 512Mi |
| CPU utilization target | 60% |
| Memory utilization target | 75% |

Suppose the workload reaches:

- CPU utilization of 90%.
- Memory utilization of 80%.

HPA recommends five replicas.

The cluster must then accommodate two additional Pods.

If existing worker nodes lack sufficient allocatable capacity, Cluster Autoscaler may provision another worker node.

Meanwhile, VPA can analyze historical consumption and recommend higher resource requests.

The resulting system addresses three different constraints:

1. Application demand requires more replicas.
2. Individual Pods may require more CPU or memory.
3. The cluster may require additional worker-node capacity.

## 14. Edge Cases and Failure Conditions

| Condition | Expected behavior |
|---|---|
| CPU request missing | CPU utilization-based HPA cannot calculate normally |
| Missing metrics | HPA cannot reliably calculate a recommendation |
| Invalid replica boundaries | Policy validation failure |
| Request exceeds limit | Resource admission failure |
| Node capacity exhausted | Pod remains Pending or Unschedulable |
| Maximum nodes reached | Cluster Autoscaler cannot add another node |
| Memory limit exceeded | Container may be terminated with OOMKilled |
| CPU limit exceeded | Container may experience CPU throttling |
| Node unavailable | Scheduling capacity decreases |
| VPA changes CPU requests | CPU-based HPA utilization can change |
| Unsuitable node constraints | Additional nodes may not solve scheduling failure |

## 15. Performance Considerations

### HPA

Replica calculations are computationally inexpensive. Monitoring data freshness and metric collection latency are more important than the arithmetic itself.

### VPA

Historical resource analysis requires sufficient observations. Recommendations based on limited or abnormal workloads can be inaccurate.

### Cluster Autoscaler

Provisioning nodes can take significantly longer than creating Pods. Infrastructure capacity and node initialization times affect recovery speed.

### Scheduling

Scheduling decisions depend on node capacity, resource requests, affinities, taints, tolerations, and other constraints.

### Database

The SQL model uses indexes on frequently accessed cluster, deployment, Pod, and metric relationships.

Historical metric retention should be managed to prevent unbounded table growth.

## 16. Security and Operational Considerations

Production scaling systems require appropriate controls.

- Restrict Kubernetes API access through RBAC.
- Limit modification of HPA and VPA policies.
- Protect cluster autoscaler infrastructure permissions.
- Apply resource quotas at namespace level.
- Use LimitRanges where appropriate.
- Monitor repeated OOM terminations.
- Monitor CPU throttling.
- Audit scaling configuration changes.
- Validate resource requests before deployment.
- Restrict access to database procedures and administrative tables.
- Protect infrastructure credentials.
- Monitor scaling events and node provisioning failures.

Autoscaling policies should also account for workload disruption, infrastructure costs, application startup time, and service availability.

## 17. Implementation Boundaries

The five implementations are educational models of Kubernetes resource-management behavior.

They do not reproduce the complete Kubernetes control plane.

| Capability | Implementation |
|---|---|
| HPA replica calculation | Implemented |
| Multiple utilization metrics | Implemented |
| Bounded VPA recommendations | Implemented |
| Node capacity calculation | Implemented |
| Basic Pod scheduling | Implemented |
| Cluster node provisioning simulation | Implemented |
| Resource request validation | Implemented |
| CPU throttling detection | Implemented |
| Memory OOM simulation | Implemented |
| Scaling event recording | Implemented in SQL |
| Asynchronous controller events | Implemented in JavaScript |
| Enterprise domain services | Implemented in Java |
| Resource allocation reporting | Implemented across implementations |

The simulations do not implement Kubernetes API authentication, actual container execution, distributed reconciliation, full scheduling predicates, real cloud-provider node provisioning, production metric collection, or Kubernetes eviction behavior.

The PostgreSQL model is an operational record and evaluation layer rather than a replacement for Kubernetes controllers.

## 18. Execution Requirements

| Deliverable | Runtime | Dependencies |
|---|---|---|
| Python | Python 3.10+ | Standard library |
| JavaScript | Node.js 18+ | Node.js standard library |
| C++17 | C++17 compiler | Standard library |
| Java | Java 17 | Java standard library |
| PostgreSQL | PostgreSQL 15+ | PostgreSQL server |

The implementations use consistent resource units:

- CPU: millicores (`m`).
- Memory: mebibytes (`Mi`).
- Utilization: percentage.
- Replica count: integer.
- Node count: integer.

These conventions prevent ambiguity when comparing resource quantities and scaling decisions across the implementations.
