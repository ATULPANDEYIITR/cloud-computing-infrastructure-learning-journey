"use strict";

/**
 * Kubernetes Storage Controller Simulation
 *
 * Node.js 18+
 *
 * Models:
 * - StorageClass policies
 * - PersistentVolume inventory
 * - PersistentVolumeClaim lifecycle
 * - Dynamic provisioning
 * - Asynchronous provisioning events
 * - StatefulSet claim ownership
 * - Reclaim and expansion operations
 * - Controller reconciliation
 *
 * No third-party dependencies.
 */

const { EventEmitter } = require("node:events");
const { randomUUID } = require("node:crypto");

const AccessMode = Object.freeze({
    RWO: "ReadWriteOnce",
    ROX: "ReadOnlyMany",
    RWX: "ReadWriteMany",
    RWOP: "ReadWriteOncePod"
});

const VolumePhase = Object.freeze({
    AVAILABLE: "Available",
    BOUND: "Bound",
    RELEASED: "Released"
});

const ClaimPhase = Object.freeze({
    PENDING: "Pending",
    BOUND: "Bound",
    LOST: "Lost"
});

const ReclaimPolicy = Object.freeze({
    DELETE: "Delete",
    RETAIN: "Retain"
});

const BindingMode = Object.freeze({
    IMMEDIATE: "Immediate",
    WAIT: "WaitForFirstConsumer"
});

class StorageError extends Error {}
class ValidationError extends StorageError {}
class ProvisioningError extends StorageError {}
class BindingError extends StorageError {}

function validateName(value) {
    if (
        typeof value !== "string" ||
        !/^[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?$/.test(value)
    ) {
        throw new ValidationError(`Invalid resource name: ${value}`);
    }
}

function validateCapacity(value) {
    if (!Number.isSafeInteger(value) || value <= 0) {
        throw new ValidationError(
            "Storage capacity must be a positive safe integer."
        );
    }
}

function validateModes(modes) {
    if (!(modes instanceof Set) || modes.size === 0) {
        throw new ValidationError("At least one access mode is required.");
    }

    for (const mode of modes) {
        if (!Object.values(AccessMode).includes(mode)) {
            throw new ValidationError(`Unsupported access mode: ${mode}`);
        }
    }
}

function delay(milliseconds) {
    return new Promise(resolve => setTimeout(resolve, milliseconds));
}

class StorageClass {
    constructor({
        name,
        provisioner,
        reclaimPolicy = ReclaimPolicy.DELETE,
        bindingMode = BindingMode.IMMEDIATE,
        allowExpansion = false,
        parameters = {}
    }) {
        validateName(name);

        if (!provisioner || typeof provisioner !== "string") {
            throw new ValidationError("Provisioner is required.");
        }

        if (!Object.values(ReclaimPolicy).includes(reclaimPolicy)) {
            throw new ValidationError("Invalid reclaim policy.");
        }

        if (!Object.values(BindingMode).includes(bindingMode)) {
            throw new ValidationError("Invalid binding mode.");
        }

        this.name = name;
        this.provisioner = provisioner;
        this.reclaimPolicy = reclaimPolicy;
        this.bindingMode = bindingMode;
        this.allowExpansion = Boolean(allowExpansion);
        this.parameters = Object.freeze({ ...parameters });
    }
}

class PersistentVolume {
    constructor({
        name,
        capacityGi,
        accessModes,
        storageClass,
        reclaimPolicy
    }) {
        validateName(name);
        validateCapacity(capacityGi);
        validateName(storageClass);
        validateModes(accessModes);

        this.name = name;
        this.capacityGi = capacityGi;
        this.accessModes = new Set(accessModes);
        this.storageClass = storageClass;
        this.reclaimPolicy = reclaimPolicy;
        this.phase = VolumePhase.AVAILABLE;
        this.claimRef = null;
        this.id = randomUUID();
    }
}

class PersistentVolumeClaim {
    constructor({
        name,
        namespace,
        requestedGi,
        accessModes,
        storageClass
    }) {
        validateName(name);
        validateName(namespace);
        validateCapacity(requestedGi);
        validateModes(accessModes);

        if (storageClass !== null && storageClass !== undefined) {
            validateName(storageClass);
        }

        this.name = name;
        this.namespace = namespace;
        this.requestedGi = requestedGi;
        this.accessModes = new Set(accessModes);
        this.storageClass = storageClass ?? null;
        this.phase = ClaimPhase.PENDING;
        this.volumeName = null;
    }

    get key() {
        return `${this.namespace}/${this.name}`;
    }
}

class StorageController extends EventEmitter {
    constructor() {
        super();

        this.storageClasses = new Map();
        this.volumes = new Map();
        this.claims = new Map();
        this.statefulSets = new Map();
        this.operationQueue = Promise.resolve();
    }

    emitEvent(type, resource, details = {}) {
        const event = Object.freeze({
            type,
            resource,
            timestamp: new Date().toISOString(),
            details
        });

        this.emit("storage", event);
    }

    addStorageClass(storageClass) {
        if (this.storageClasses.has(storageClass.name)) {
            throw new ValidationError("StorageClass already exists.");
        }

        this.storageClasses.set(storageClass.name, storageClass);

        this.emitEvent("StorageClassCreated", storageClass.name);
    }

    addVolume(volume) {
        if (this.volumes.has(volume.name)) {
            throw new ValidationError("PersistentVolume already exists.");
        }

        if (!this.storageClasses.has(volume.storageClass)) {
            throw new ValidationError("Unknown StorageClass.");
        }

        this.volumes.set(volume.name, volume);

        this.emitEvent("PersistentVolumeCreated", volume.name);
    }

    compatible(volume, claim) {
        return (
            volume.phase === VolumePhase.AVAILABLE &&
            volume.capacityGi >= claim.requestedGi &&
            volume.storageClass === claim.storageClass &&
            [...claim.accessModes].every(
                mode => volume.accessModes.has(mode)
            )
        );
    }

    async createClaim(claim) {
        if (this.claims.has(claim.key)) {
            throw new ValidationError("PVC already exists.");
        }

        if (
            claim.storageClass &&
            !this.storageClasses.has(claim.storageClass)
        ) {
            throw new ValidationError("Unknown StorageClass.");
        }

        this.claims.set(claim.key, claim);

        this.emitEvent("PersistentVolumeClaimCreated", claim.key);

        if (claim.storageClass) {
            const policy = this.storageClasses.get(claim.storageClass);

            if (policy.bindingMode === BindingMode.IMMEDIATE) {
                await this.reconcileClaim(claim.key);
            }
        }

        return claim;
    }

    async reconcileClaim(key) {
        const claim = this.claims.get(key);

        if (!claim) {
            throw new StorageError("PVC does not exist.");
        }

        if (claim.phase !== ClaimPhase.PENDING) {
            return claim;
        }

        const candidates = [...this.volumes.values()]
            .filter(volume => this.compatible(volume, claim))
            .sort((a, b) =>
                a.capacityGi - b.capacityGi ||
                a.name.localeCompare(b.name)
            );

        if (candidates.length > 0) {
            this.bind(claim, candidates[0]);
            return claim;
        }

        if (!claim.storageClass) {
            this.emitEvent("ClaimPending", key);
            return claim;
        }

        const policy = this.storageClasses.get(claim.storageClass);

        if (policy.bindingMode === BindingMode.WAIT) {
            this.emitEvent("ProvisioningDeferred", key);
            return claim;
        }

        await this.provision(claim, policy);

        return claim;
    }

    bind(claim, volume) {
        if (!this.compatible(volume, claim)) {
            throw new BindingError("Incompatible volume.");
        }

        volume.phase = VolumePhase.BOUND;
        volume.claimRef = claim.key;

        claim.phase = ClaimPhase.BOUND;
        claim.volumeName = volume.name;

        this.emitEvent("VolumeBound", claim.key, {
            volume: volume.name
        });
    }

    async provision(claim, policy) {
        if (
            policy.provisioner === "kubernetes.io/no-provisioner"
        ) {
            throw new ProvisioningError(
                "StorageClass requires manually created volumes."
            );
        }

        // The queue serializes provisioning state mutations.
        const operation = this.operationQueue.then(async () => {
            await delay(10);

            const name = `dynamic-${randomUUID().slice(0, 12)}`;

            const volume = new PersistentVolume({
                name,
                capacityGi: claim.requestedGi,
                accessModes: claim.accessModes,
                storageClass: policy.name,
                reclaimPolicy: policy.reclaimPolicy
            });

            this.volumes.set(name, volume);
            this.bind(claim, volume);

            this.emitEvent("ProvisioningCompleted", name);
        });

        this.operationQueue = operation.catch(() => {});

        await operation;
    }

    async scheduleClaim(key) {
        const claim = this.claims.get(key);

        if (!claim) {
            throw new StorageError("PVC does not exist.");
        }

        if (claim.phase === ClaimPhase.BOUND) {
            return;
        }

        await this.reconcileClaim(key);
    }

    expandClaim(key, newCapacityGi) {
        validateCapacity(newCapacityGi);

        const claim = this.claims.get(key);

        if (!claim || claim.phase !== ClaimPhase.BOUND) {
            throw new StorageError("Claim must be bound before expansion.");
        }

        if (newCapacityGi <= claim.requestedGi) {
            throw new ValidationError(
                "Expansion must increase requested capacity."
            );
        }

        const policy = this.storageClasses.get(claim.storageClass);

        if (!policy.allowExpansion) {
            throw new StorageError("Expansion is disabled.");
        }

        const volume = this.volumes.get(claim.volumeName);

        volume.capacityGi = newCapacityGi;
        claim.requestedGi = newCapacityGi;

        this.emitEvent("VolumeExpanded", key, {
            capacityGi: newCapacityGi
        });
    }

    deleteClaim(key) {
        const claim = this.claims.get(key);

        if (!claim) {
            throw new StorageError("Claim does not exist.");
        }

        if (claim.phase === ClaimPhase.BOUND) {
            const volume = this.volumes.get(claim.volumeName);

            volume.claimRef = null;

            if (volume.reclaimPolicy === ReclaimPolicy.DELETE) {
                this.volumes.delete(volume.name);

                this.emitEvent("VolumeDeleted", volume.name);
            } else {
                volume.phase = VolumePhase.RELEASED;

                this.emitEvent("VolumeRetained", volume.name);
            }
        }

        this.claims.delete(key);

        this.emitEvent("ClaimDeleted", key);
    }

    async createStatefulSet({
        name,
        namespace,
        replicas,
        claimTemplate
    }) {
        validateName(name);
        validateName(namespace);

        if (
            !Number.isInteger(replicas) ||
            replicas < 0 ||
            replicas > 1000
        ) {
            throw new ValidationError("Invalid replica count.");
        }

        const key = `${namespace}/${name}`;

        if (this.statefulSets.has(key)) {
            throw new ValidationError("StatefulSet already exists.");
        }

        const statefulSet = {
            name,
            namespace,
            replicas,
            readyReplicas: 0,
            phase: "Pending",
            claims: []
        };

        this.statefulSets.set(key, statefulSet);

        for (let ordinal = 0; ordinal < replicas; ordinal++) {
            const claim = new PersistentVolumeClaim({
                ...claimTemplate,
                name: `${name}-${ordinal}`,
                namespace
            });

            await this.createClaim(claim);
            await this.scheduleClaim(claim.key);

            statefulSet.claims.push(claim.key);

            if (claim.phase !== ClaimPhase.BOUND) {
                statefulSet.phase = "Pending";
                return statefulSet;
            }

            statefulSet.readyReplicas++;
        }

        statefulSet.phase = "Running";

        this.emitEvent("StatefulSetReady", key, {
            replicas: statefulSet.readyReplicas
        });

        return statefulSet;
    }

    deleteStatefulSet(key) {
        const statefulSet = this.statefulSets.get(key);

        if (!statefulSet) {
            throw new StorageError("StatefulSet does not exist.");
        }

        // StatefulSet deletion and PVC deletion are separate operations.
        this.statefulSets.delete(key);

        this.emitEvent("StatefulSetDeleted", key, {
            retainedClaims: statefulSet.claims
        });
    }

    report() {
        return {
            storageClasses: [...this.storageClasses.keys()],
            volumes: [...this.volumes.values()].map(volume => ({
                name: volume.name,
                capacityGi: volume.capacityGi,
                phase: volume.phase,
                claimRef: volume.claimRef
            })),
            claims: [...this.claims.values()].map(claim => ({
                key: claim.key,
                phase: claim.phase,
                volumeName: claim.volumeName
            })),
            statefulSets: [...this.statefulSets.values()]
        };
    }
}

async function main() {
    const controller = new StorageController();

    controller.on("storage", event => {
        console.log(
            `[${event.type}] ${event.resource}`,
            event.details
        );
    });

    controller.addStorageClass(new StorageClass({
        name: "production-ssd",
        provisioner: "example.csi.storage.k8s.io",
        reclaimPolicy: ReclaimPolicy.DELETE,
        bindingMode: BindingMode.IMMEDIATE,
        allowExpansion: true,
        parameters: {
            type: "ssd",
            encrypted: "true"
        }
    }));

    controller.addStorageClass(new StorageClass({
        name: "deferred-storage",
        provisioner: "example.csi.storage.k8s.io",
        reclaimPolicy: ReclaimPolicy.RETAIN,
        bindingMode: BindingMode.WAIT,
        allowExpansion: true
    }));

    controller.addVolume(new PersistentVolume({
        name: "manual-pv-01",
        capacityGi: 200,
        accessModes: new Set([AccessMode.RWO]),
        storageClass: "production-ssd",
        reclaimPolicy: ReclaimPolicy.RETAIN
    }));

    const staticClaim = new PersistentVolumeClaim({
        name: "backup",
        namespace: "production",
        requestedGi: 100,
        accessModes: new Set([AccessMode.RWO]),
        storageClass: "production-ssd"
    });

    await controller.createClaim(staticClaim);

    const database = await controller.createStatefulSet({
        name: "postgres",
        namespace: "production",
        replicas: 3,
        claimTemplate: {
            requestedGi: 50,
            accessModes: new Set([AccessMode.RWO]),
            storageClass: "production-ssd"
        }
    });

    if (database.phase !== "Running") {
        throw new StorageError("StatefulSet failed to become ready.");
    }

    controller.expandClaim("production/postgres-0", 100);

    controller.deleteStatefulSet("production/postgres");

    if (!controller.claims.has("production/postgres-0")) {
        throw new StorageError("PVC retention invariant failed.");
    }

    controller.deleteClaim("production/backup");

    console.log("\nFINAL STORAGE INVENTORY");

    console.log(JSON.stringify(controller.report(), null, 2));

    try {
        validateCapacity(-5);
    } catch (error) {
        if (!(error instanceof ValidationError)) {
            throw error;
        }

        console.log("\nExpected validation error:", error.message);
    }
}

main().catch(error => {
    console.error("Storage controller failure:", error.message);
    process.exitCode = 1;
});
