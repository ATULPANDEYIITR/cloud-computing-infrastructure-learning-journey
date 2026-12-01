# Kubernetes Storage: Persistent Volumes, Persistent Volume Claims, Storage Classes, and StatefulSets

## 1. Storage Architecture

Kubernetes storage separates the lifecycle of storage infrastructure from the lifecycle of application workloads.

Containers have an ephemeral writable filesystem. Data written only to that filesystem can be lost when a container is replaced. Persistent storage provides a separate lifecycle so that application data can survive container and Pod replacement.

The storage architecture contains four principal resources:

| Resource | Responsibility | Scope |
|---|---|---|
| PersistentVolume (PV) | Represents provisioned storage capacity | Cluster |
| PersistentVolumeClaim (PVC) | Requests storage and access capabilities | Namespace |
| StorageClass | Defines provisioning and storage policies | Cluster |
| StatefulSet | Manages workloads with stable identities and storage associations | Namespace |

Their relationship is:

StorageClass
    |
    v
Provisioning policy
    |
    v
PersistentVolume
    |
    ^ 
PersistentVolumeClaim
    |
    v
Pod / StatefulSet

A StorageClass defines how storage is provisioned. A PV represents an actual storage resource. A PVC requests an appropriate resource. A StatefulSet associates persistent claims with individual application replicas.

These resources are separate Kubernetes API objects. Their lifecycles are coordinated by controllers rather than being implemented as a single object.

## 2. Persistent Volumes

### 2.1 Definition

A PersistentVolume is a cluster-level representation of storage made available to Kubernetes.

It represents a storage resource independently of an individual Pod or PVC.

A PV can be backed by:

- Cloud block storage.
- Network-attached storage.
- Distributed storage systems.
- Local storage.
- Storage exposed through a Container Storage Interface driver.

The PV describes storage capacity, access capabilities, reclaim behavior, and its storage class.

### 2.2 Capacity

Capacity describes the amount of storage available to a claim.

For example:

- PV capacity: 200 Gi.
- PVC request: 100 Gi.

The volume satisfies the capacity requirement because its capacity is greater than or equal to the request.

A claim requesting 250 Gi cannot bind to that volume.

Kubernetes storage allocation is not equivalent to allocating an ordinary filesystem directory. Actual storage behavior depends on the underlying provisioner and storage implementation.

### 2.3 Access Modes

Access modes describe how a volume can be mounted by workloads.

| Access mode | Meaning |
|---|---|
| ReadWriteOnce (RWO) | Read-write mounting from a single node |
| ReadOnlyMany (ROX) | Read-only mounting from multiple nodes |
| ReadWriteMany (RWX) | Read-write mounting from multiple nodes |
| ReadWriteOncePod (RWOP) | Read-write mounting by a single Pod |

An important distinction is that RWO generally describes node-level access, not necessarily a single Pod. Multiple Pods on the same node may be able to use an RWO volume, depending on the storage implementation.

RWOP provides a stronger single-Pod mounting restriction.

Access modes describe mounting capabilities. They do not independently guarantee filesystem-level coordination, application consistency, or database transaction safety.

### 2.4 PersistentVolume Lifecycle

The principal PV phases are:

| Phase | Meaning |
|---|---|
| Available | Volume is available for binding |
| Bound | Volume is associated with a PVC |
| Released | PVC was deleted, but the volume has not been reclaimed |
| Failed | Volume encountered an unrecoverable provisioning or operational failure |

The normal lifecycle is:

Available → Bound → Released

A Released volume is not automatically available for another claim.

With a Retain reclaim policy, administrative reclamation is necessary before reuse.

## 3. Persistent Volume Claims

### 3.1 Definition

A PersistentVolumeClaim is a namespaced request for storage.

A PVC specifies:

- Requested capacity.
- Access modes.
- StorageClass.
- Optional volume-selection constraints.

An application references the PVC rather than directly managing the underlying storage infrastructure.

This abstraction allows application deployment definitions to remain relatively independent of the physical storage implementation.

### 3.2 Binding

Binding connects a PVC with a compatible PV.

The matching process considers:

1. Requested capacity.
2. Access modes.
3. StorageClass compatibility.
4. Additional volume-selection constraints.
5. Volume availability.

A PVC generally transitions through:

Pending → Bound

If no compatible volume or provisioning mechanism is available, the PVC remains Pending.

A Pending claim does not necessarily indicate an application error. It can indicate that storage capacity is unavailable, provisioning has failed, or scheduling constraints have not yet been satisfied.

### 3.3 Static and Dynamic Provisioning

**Static provisioning**

An administrator creates PV resources before application claims are submitted.

The PVC binds to an existing compatible PV.

Workflow:

Administrator
    |
    v
Create PV
    |
    v
Application creates PVC
    |
    v
Kubernetes matches PV and PVC
    |
    v
Bound

Static provisioning is useful when storage resources are manually managed or when existing storage must be exposed to Kubernetes.

**Dynamic provisioning**

A PVC requests storage through a StorageClass.

A compatible provisioner creates the required backing storage and makes it available through a PV.

Workflow:

Application creates PVC
    |
    v
StorageClass selected
    |
    v
Provisioner receives request
    |
    v
Backing storage created
    |
    v
PV registered
    |
    v
PVC bound

Dynamic provisioning reduces manual volume administration.

It depends on an operational provisioner and compatible storage infrastructure.

## 4. Storage Classes

### 4.1 Definition

A StorageClass provides a mechanism for describing storage provisioning policies.

It separates storage requests from the implementation details of the storage backend.

A StorageClass can specify:

- Provisioner.
- Reclaim policy.
- Binding mode.
- Expansion support.
- Provisioner-specific parameters.

Example policy:

| Attribute | Example |
|---|---|
| Name | fast-ssd |
| Provisioner | CSI storage driver |
| Reclaim policy | Delete |
| Binding mode | Immediate |
| Expansion | Enabled |
| Parameters | SSD type, encryption |

StorageClass parameters are provisioner-specific. A parameter accepted by one CSI driver might not be supported by another.

### 4.2 Provisioners

A provisioner connects Kubernetes storage requests with an actual storage backend.

The Container Storage Interface (CSI) provides a standard interface between container orchestration platforms and storage systems.

A CSI implementation can provide operations such as:

- CreateVolume.
- DeleteVolume.
- ControllerPublishVolume.
- ControllerUnpublishVolume.
- NodeStageVolume.
- NodePublishVolume.
- ControllerExpandVolume.
- NodeExpandVolume.

Not every operation is required for every storage driver.

The availability of an operation depends on the driver's capabilities and configuration.

### 4.3 Reclaim Policies

The reclaim policy controls what happens to the backing PV after its claim is released.

| Policy | Behavior | Typical consideration |
|---|---|---|
| Retain | Preserves the PV and backing storage for manual reclamation | Data preservation |
| Delete | Requests deletion of the backing storage through the provisioner | Automated lifecycle management |

Retain is useful for important datasets and manually managed storage.

Delete is useful for disposable application storage when automatic cleanup is appropriate.

A Delete policy should not be interpreted as a backup mechanism. Important data requires independent backup and recovery controls.

### 4.4 Binding Modes

Two important binding modes are:

**Immediate**

The PV binding or provisioning process starts when the PVC is created.

This is suitable when storage placement does not need to depend on the eventual Pod location.

**WaitForFirstConsumer**

Provisioning and binding are delayed until a consuming Pod exists.

This allows storage provisioning to consider scheduling requirements such as:

- Node topology.
- Availability zones.
- Storage accessibility.
- Pod scheduling constraints.

It is especially relevant to topology-aware storage systems.

A PVC using this mode may remain Pending before a consumer Pod is scheduled. That state is not automatically a provisioning failure.

### 4.5 Volume Expansion

Some StorageClasses permit volume expansion.

The application can request an increase in PVC capacity.

For example:

Initial request: 50 Gi

Updated request: 100 Gi

Expansion can require:

1. A StorageClass that permits expansion.
2. A CSI driver supporting the required expansion operations.
3. A compatible backing storage system.
4. Filesystem expansion where applicable.

An increased requested capacity does not necessarily mean that every filesystem has immediately completed its expansion.

Expansion should be monitored independently from application readiness.

## 5. StatefulSets

### 5.1 Definition

A StatefulSet manages applications that require stable identities and persistent storage associations.

It is commonly used for:

- Databases.
- Distributed storage systems.
- Message brokers.
- Stateful clusters.
- Replicated data services.

A Deployment is generally appropriate for interchangeable replicas. A StatefulSet is appropriate when replica identity and storage association matter.

### 5.2 Stable Pod Identity

StatefulSet replicas receive stable ordinal identities.

For a StatefulSet named `postgres` with three replicas:

- `postgres-0`
- `postgres-1`
- `postgres-2`

These identities remain associated with their respective ordinal positions across ordinary Pod replacement.

A StatefulSet also provides stable network identity through its associated service configuration.

### 5.3 Volume Claim Templates

A StatefulSet can define a volume claim template.

The controller creates a distinct PVC for each replica.

For example:

StatefulSet: postgres

Volume claim template: data

| Replica | PVC |
|---|---|
| postgres-0 | data-postgres-0 |
| postgres-1 | data-postgres-1 |
| postgres-2 | data-postgres-2 |

The resulting claims are independent resources.

Each replica receives its own persistent storage association.

This is important for databases in which replicas maintain separate data directories.

### 5.4 StatefulSet Scaling

When a StatefulSet scales from three replicas to five, additional ordinal identities are created.

New claims are generated according to the volume claim template.

Scaling down does not automatically imply that the associated storage should be deleted.

PVC retention behavior depends on the StatefulSet PVC retention policy and the relevant storage lifecycle configuration.

The default behavior should not be confused with automatic data cleanup.

### 5.5 StatefulSet Deletion

Deleting a StatefulSet and deleting its PVCs are separate operations.

This distinction protects persistent data from being removed merely because the workload controller is deleted.

A StatefulSet deletion does not inherently delete all its associated PVCs.

PVC deletion can subsequently trigger PV reclamation according to the applicable reclaim policy.

## 6. Relationship Between the Four Resources

The four resources perform different responsibilities.

| Resource | Primary question answered |
|---|---|
| PersistentVolume | What storage resource exists? |
| PersistentVolumeClaim | What storage does the application require? |
| StorageClass | How should the storage be provisioned? |
| StatefulSet | Which persistent storage belongs to each workload replica? |

Their relationship is complementary rather than interchangeable.

A StorageClass does not itself represent allocated storage.

A PVC does not itself represent the underlying physical disk.

A PV does not define the complete application lifecycle.

A StatefulSet does not replace the PV/PVC binding mechanism.

## 7. Implementation Architecture

The five source files provide different engineering perspectives on the same storage domain.

| File | Engineering perspective | Main implementation |
|---|---|---|
| Python | Domain simulation | Storage lifecycle and assertions |
| JavaScript | Event-driven controller | Asynchronous provisioning and event emission |
| C++17 | Resource management engine | PV/PVC matching and lifecycle state |
| Java 17 | Enterprise service architecture | Domain types, provisioner interface, service layer |
| PostgreSQL | Relational storage inventory | Constraints, transactions, triggers, procedures, reporting |

### 7.1 Python Implementation

The Python implementation uses dataclasses and enums to represent Kubernetes storage objects.

`StorageCluster` acts as the central lifecycle manager.

Its principal operations include:

- Registering StorageClasses.
- Creating PVs.
- Creating PVCs.
- Matching claims against available volumes.
- Provisioning dynamic volumes.
- Expanding claims.
- Applying reclaim policies.
- Creating StatefulSets.

The `compatible()` function evaluates the basic binding requirements.

The implementation uses dictionaries for resource lookup, making resource retrieval approximately O(1) on average.

Volume selection requires sorting compatible candidates, with a worst-case complexity of O(V log V), where V is the number of available volumes.

The model is an educational simulator rather than a complete Kubernetes API implementation.

### 7.2 JavaScript Implementation

The JavaScript implementation emphasizes event-driven state management.

`StorageController` extends Node.js `EventEmitter`.

Resource changes generate structured events that other components can consume.

Asynchronous provisioning uses Promises and a serialized operation queue.

The queue prevents concurrent provisioning operations from performing conflicting mutations in the simulator.

This is a simplified controller design. Production storage controllers require stronger concurrency handling, durable reconciliation, retries, and idempotent operations.

### 7.3 C++17 Implementation

The C++ implementation emphasizes explicit resource ownership and deterministic state transitions.

Its principal structures include:

- `StorageClass`
- `PersistentVolume`
- `PersistentVolumeClaim`
- `StatefulSet`

STL maps provide indexed resource storage.

STL sets represent access modes.

The implementation uses exceptions for invalid resource states and incompatible volume bindings.

It also includes an independent repository merge-policy evaluation example. That example is separate from Kubernetes storage and does not participate in PV/PVC provisioning.

### 7.4 Java 17 Implementation

The Java implementation uses an enterprise-oriented service architecture.

Its principal components are:

- Immutable StoragePolicy records.
- PersistentVolume domain objects.
- PersistentVolumeClaim domain objects.
- StatefulSet domain objects.
- StorageProvisioner interface.
- DynamicProvisioner implementation.
- StorageService lifecycle manager.

The provisioner interface separates storage allocation from lifecycle management.

This makes the architecture suitable for extending the simulator with additional provisioning implementations.

The service maintains resource inventories and records lifecycle events.

### 7.5 PostgreSQL Implementation

The PostgreSQL implementation models storage resources using relational tables.

The main relationships are:

StorageClass
    |
    +---- PersistentVolume
    |
    +---- PersistentVolumeClaim
                  |
                  +---- PersistentVolume
                  |
                  +---- StatefulSet Replica
                              |
                              +---- Volume Claim Template

The database uses:

- Primary keys for resource identity.
- Foreign keys for relationships.
- Unique constraints for resource naming.
- Check constraints for capacity and access modes.
- Triggers for binding validation.
- Functions for claim creation and expansion.
- Procedures for reconciliation and deletion.
- Views for eligibility and capacity reports.
- Transactions for consistent storage operations.

The relational implementation uses transactions to prevent partial updates during binding.

The `FOR UPDATE` clause locks relevant records while they are being reconciled.

`SKIP LOCKED` prevents a transaction from selecting a volume already locked by another transaction.

The schema represents an inventory and workflow model. It does not replace Kubernetes controllers, etcd, CSI drivers, or the Kubernetes API.

## 8. Storage Lifecycle and State Transitions

### 8.1 PVC Lifecycle

The main PVC lifecycle is:

Pending
   |
   v
Matching or provisioning
   |
   v
Bound
   |
   v
Claim deletion

A claim can remain Pending when:

- No compatible PV exists.
- The provisioner is unavailable.
- A StorageClass is incorrectly configured.
- The binding mode is waiting for a consumer.
- Storage topology prevents allocation.

A Lost claim indicates that its previously associated storage resource is no longer available.

### 8.2 PV Lifecycle

The PV lifecycle is:

Available
   |
   v
Bound
   |
   v
Released
   |
   v
Administrative reclamation

Under Delete, the provisioner can remove the underlying storage.

Under Retain, the underlying storage remains available for manual recovery or reclamation.

### 8.3 Reconciliation

Kubernetes controllers operate through reconciliation.

A controller compares the desired state with the observed state and attempts to move the system toward the desired state.

For example:

Desired state:
A PVC requesting 100 Gi is bound to a compatible PV.

Observed state:
The PVC is Pending.

Controller action:
Search available PVs or invoke the configured provisioner.

Result:
The PVC becomes Bound when provisioning and binding succeed.

Reconciliation is not a one-time operation. Controllers repeatedly observe and evaluate resource state.

This model supports recovery from transient failures and changes in resource availability.

## 9. Practical Storage Scenarios

### Scenario A: Static Storage Allocation

An administrator creates a 200 Gi PV.

An application requests 100 Gi through a PVC.

The claim can bind to the PV because the capacity and access requirements are compatible.

The remaining capacity is not automatically allocated to another independent claim. A PV is bound as a whole resource.

### Scenario B: Dynamic Database Storage

A database StatefulSet requests three replicas.

Its volume claim template requests 50 Gi per replica.

The StatefulSet produces three claims and corresponding storage associations.

Each replica maintains a separate persistent data volume.

This design prevents multiple database replicas from unintentionally sharing one writable data directory.

### Scenario C: Delayed Provisioning

A StorageClass uses `WaitForFirstConsumer`.

The PVC is created but remains Pending.

Once a consumer Pod exists, scheduling and storage provisioning can consider topology requirements.

The Pending phase is expected before the scheduling decision.

### Scenario D: Storage Expansion

An application originally requests 50 Gi.

The PVC is updated to request 100 Gi.

The operation requires compatible StorageClass and CSI driver capabilities.

The storage system and filesystem may complete expansion at different stages.

### Scenario E: Retaining Critical Data

A database volume uses a Retain reclaim policy.

Its PVC is deleted.

The PV enters Released, and the underlying storage remains available.

An administrator must perform the appropriate recovery or reclamation procedure before the storage can be safely reused.

## 10. Validation and Failure Conditions

| Failure condition | Expected behavior |
|---|---|
| Negative capacity | Reject the request |
| Unknown StorageClass | Reject the claim |
| Duplicate resource name | Reject resource creation |
| Insufficient capacity | Keep claim Pending or fail provisioning |
| Unsupported access mode | Reject binding |
| Missing provisioner | Provisioning failure |
| Expansion disabled | Reject expansion |
| Missing backing volume | Report storage inconsistency |
| Retain policy | Preserve the released volume |
| Delete policy | Request backing storage deletion |
| StatefulSet replica without storage | Replica cannot become storage-ready |

The implementations validate basic resource compatibility.

They do not reproduce every Kubernetes admission rule, storage topology constraint, CSI capability, or scheduling condition.

## 11. Security and Reliability

Persistent storage requires security controls beyond successful provisioning.

Important controls include:

**Encryption**

Use storage-provider encryption and appropriate key-management policies.

**Access control**

Apply Kubernetes RBAC to restrict access to PVs, PVCs, StorageClasses, and storage-related resources.

**Namespace isolation**

Use namespace boundaries and admission policies to control application access to storage resources.

**Secret management**

Protect credentials used by CSI drivers and storage backends.

**Backup and recovery**

Maintain independent backups and verify restoration procedures.

**Monitoring**

Monitor storage capacity, provisioning latency, mount failures, expansion failures, and backend availability.

**Data retention**

Use appropriate reclaim policies for the sensitivity and retention requirements of application data.

**Filesystem permissions**

Use appropriate ownership, permissions, security contexts, and filesystem policies.

**Availability**

Consider storage replication, failure domains, topology constraints, and recovery time objectives.

## 12. Performance Considerations

Storage performance depends on the underlying storage system and its integration with Kubernetes.

Important factors include:

| Factor | Operational effect |
|---|---|
| IOPS | Number of input/output operations |
| Throughput | Amount of data transferred per unit of time |
| Latency | Time required to complete an operation |
| Volume topology | Determines where storage can be attached |
| Provisioning time | Affects workload startup |
| Filesystem | Influences metadata and data operations |
| Queue depth | Influences concurrent storage operations |
| Replication | Affects durability and write performance |

For database workloads, storage selection should account for write latency, durability, filesystem behavior, and recovery requirements.

Capacity alone is not a sufficient measure of storage performance.

## 13. Limitations of the Implementations

The source files intentionally provide storage lifecycle models rather than complete Kubernetes distributions.

| Capability | Implementation status |
|---|---|
| PV/PVC resource modeling | Implemented |
| Basic binding rules | Implemented |
| Static provisioning | Implemented |
| Dynamic provisioning simulation | Implemented |
| StorageClass policies | Implemented |
| Reclaim policy simulation | Implemented |
| StatefulSet claim generation | Implemented |
| Capacity expansion simulation | Implemented |
| Event logging | Implemented |
| Relational integrity checks | Implemented |
| Real CSI communication | Not implemented |
| Kubernetes API communication | Not implemented |
| Actual block-device mounting | Not implemented |
| Real filesystem expansion | Not implemented |
| Production-grade distributed reconciliation | Not implemented |
| Snapshot and restore operations | Not implemented |
| Full topology-aware scheduling | Not implemented |

The SQL schema is an independent relational model. It should not be treated as a replacement for Kubernetes' native resource store.

The Python, JavaScript, C++17, and Java implementations are simulations and do not make actual changes to a Kubernetes cluster.

## 14. Technical Terminology

| Term | Definition |
|---|---|
| PV | Cluster-level persistent storage resource |
| PVC | Namespaced request for persistent storage |
| StorageClass | Storage provisioning policy |
| CSI | Container Storage Interface |
| Provisioner | Component responsible for creating or managing storage |
| Reclaim policy | Rule governing storage behavior after claim release |
| Binding | Association between a PV and PVC |
| Dynamic provisioning | Automatic creation of storage in response to a claim |
| Static provisioning | Administrator-created storage resources |
| StatefulSet | Controller for workloads requiring stable identities |
| Volume claim template | StatefulSet specification used to generate individual PVCs |
| Mount | Making a storage filesystem accessible to a container |
| Topology | Physical or logical placement constraints for storage |
| Reconciliation | Repeated comparison and correction of observed and desired state |
| Volume expansion | Increasing the requested and supported storage capacity |

## 15. Execution and File Structure

| File | Runtime | Execution |
|---|---|---|
| Python | Python 3.10+ | `python kubernetes_storage.py` |
| JavaScript | Node.js 18+ | `node kubernetes_storage.js` |
| C++17 | C++17 compiler | `g++ -std=c++17 -O2 -Wall -Wextra -pedantic kubernetes_storage.cpp -o storage_engine` |
| Java | Java 17 | `javac KubernetesStorageEnterprise.java` followed by `java KubernetesStorageEnterprise` |
| PostgreSQL | PostgreSQL 15+ | Execute the SQL file using `psql` |

The implementations use standard libraries and do not require third-party programming-language dependencies.

The PostgreSQL script creates its own schema and objects within a transaction.
