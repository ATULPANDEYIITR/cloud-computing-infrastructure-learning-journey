"use strict";

/*
 * Event-driven infrastructure configuration manager.
 *
 * Features:
 * - Desired-state reconciliation
 * - Asynchronous resource adapters
 * - Dependency scheduling
 * - Idempotency keys
 * - Configuration drift detection
 * - Change events and audit records
 * - Failure recovery
 * - Policy validation
 *
 * Runtime: Node.js 18+
 * Dependencies: Node.js standard library only.
 */

const { EventEmitter } = require("node:events");
const crypto = require("node:crypto");
const assert = require("node:assert/strict");

const ResourceType = Object.freeze({
    PACKAGE: "package",
    SERVICE: "service",
    FILE: "file",
    SETTING: "setting"
});

const ResourceState = Object.freeze({
    APPLIED: "applied",
    UNCHANGED: "unchanged",
    FAILED: "failed",
    ROLLED_BACK: "rolled_back"
});

class ConfigurationError extends Error {
    constructor(message) {
        super(message);
        this.name = "ConfigurationError";
    }
}

class ValidationError extends ConfigurationError {
    constructor(message) {
        super(message);
        this.name = "ValidationError";
    }
}

class DependencyError extends ConfigurationError {
    constructor(message) {
        super(message);
        this.name = "DependencyError";
    }
}

class IdempotencyConflictError extends ConfigurationError {
    constructor(message) {
        super(message);
        this.name = "IdempotencyConflictError";
    }
}

function canonicalize(value) {
    if (Array.isArray(value)) {
        return value.map(canonicalize);
    }

    if (value !== null && typeof value === "object") {
        return Object.fromEntries(
            Object.keys(value)
                .sort()
                .map(key => [key, canonicalize(value[key])])
        );
    }

    return value;
}

function fingerprint(value) {
    return crypto
        .createHash("sha256")
        .update(JSON.stringify(canonicalize(value)))
        .digest("hex");
}

function clone(value) {
    return structuredClone(value);
}

class Resource {
    constructor({
        id,
        type,
        name,
        desired,
        dependencies = []
    }) {
        this.id = id;
        this.type = type;
        this.name = name;
        this.desired = clone(desired);
        this.dependencies = [...dependencies];

        this.validate();
    }

    validate() {
        if (
            typeof this.id !== "string" ||
            !/^[a-zA-Z0-9_.-]{1,100}$/.test(this.id)
        ) {
            throw new ValidationError("Invalid resource ID.");
        }

        if (
            typeof this.name !== "string" ||
            this.name.length === 0 ||
            this.name.length > 200
        ) {
            throw new ValidationError("Invalid resource name.");
        }

        if (!Object.values(ResourceType).includes(this.type)) {
            throw new ValidationError("Unsupported resource type.");
        }

        if (
            this.desired === null ||
            typeof this.desired !== "object" ||
            Array.isArray(this.desired)
        ) {
            throw new ValidationError("Desired state must be an object.");
        }

        if (
            !Array.isArray(this.dependencies) ||
            new Set(this.dependencies).size !== this.dependencies.length
        ) {
            throw new ValidationError("Invalid dependency list.");
        }

        if (this.dependencies.includes(this.id)) {
            throw new ValidationError("Self-dependency is prohibited.");
        }

        switch (this.type) {
            case ResourceType.PACKAGE:
                if (
                    typeof this.desired.version !== "string" ||
                    !this.desired.version.trim()
                ) {
                    throw new ValidationError(
                        "Package version is required."
                    );
                }
                break;

            case ResourceType.SERVICE:
                if (
                    !["running", "stopped"].includes(this.desired.state) ||
                    typeof this.desired.enabled !== "boolean"
                ) {
                    throw new ValidationError(
                        "Invalid service configuration."
                    );
                }
                break;

            case ResourceType.FILE:
                if (
                    typeof this.desired.content !== "string" ||
                    !/^0[0-7]{3}$/.test(this.desired.mode || "0644")
                ) {
                    throw new ValidationError(
                        "Invalid file content or permissions."
                    );
                }

                if (
                    this.name.startsWith("/") ||
                    this.name.split(/[\\/]/).includes("..")
                ) {
                    throw new ValidationError(
                        "Unsafe file path."
                    );
                }
                break;

            case ResourceType.SETTING:
                if (!Object.hasOwn(this.desired, "value")) {
                    throw new ValidationError(
                        "Setting value is required."
                    );
                }
                break;
        }
    }

    toDesiredState() {
        return {
            type: this.type,
            name: this.name,
            configuration: clone(this.desired)
        };
    }
}

/*
 * Adapter contract:
 * read(resource) returns the current resource state.
 * write(resource, desiredState) applies the configuration.
 *
 * This adapter is deliberately in-memory. Real adapters must use
 * authenticated and authorized infrastructure APIs.
 */
class MemoryAdapter {
    constructor() {
        this.resources = new Map();
        this.failNextWrite = false;
    }

    async read(resource) {
        const value = this.resources.get(resource.id);
        return value ? clone(value) : null;
    }

    async write(resource, desiredState) {
        if (this.failNextWrite) {
            this.failNextWrite = false;
            throw new ConfigurationError(
                `Simulated failure writing ${resource.id}.`
            );
        }

        this.resources.set(resource.id, clone(desiredState));
    }

    async remove(resourceId) {
        this.resources.delete(resourceId);
    }

    async restore(resourceId, previous) {
        if (previous === null) {
            this.resources.delete(resourceId);
        } else {
            this.resources.set(resourceId, clone(previous));
        }
    }
}

class PolicyEngine {
    constructor({
        allowUnpinnedPackageVersions = false,
        maximumResources = 1000,
        allowServiceShutdown = true
    } = {}) {
        this.allowUnpinnedPackageVersions =
            allowUnpinnedPackageVersions;
        this.maximumResources = maximumResources;
        this.allowServiceShutdown = allowServiceShutdown;
    }

    evaluate(resources) {
        if (resources.length > this.maximumResources) {
            throw new ValidationError("Resource limit exceeded.");
        }

        for (const resource of resources) {
            if (
                resource.type === ResourceType.PACKAGE &&
                !this.allowUnpinnedPackageVersions &&
                !/^\d+\.\d+\.\d+$/.test(resource.desired.version)
            ) {
                throw new ValidationError(
                    `Package ${resource.name} must use an exact version.`
                );
            }

            if (
                resource.type === ResourceType.SERVICE &&
                resource.desired.state === "stopped" &&
                !this.allowServiceShutdown
            ) {
                throw new ValidationError(
                    `Service shutdown is prohibited: ${resource.name}.`
                );
            }
        }
    }
}

class ConfigurationManager extends EventEmitter {
    constructor(adapter, policy = new PolicyEngine()) {
        super();

        this.adapter = adapter;
        this.policy = policy;

        this.operations = new Map();
        this.audit = [];
        this.revision = 0;
    }

    sortDependencies(resources) {
        const byId = new Map();

        for (const resource of resources) {
            if (byId.has(resource.id)) {
                throw new ValidationError(
                    `Duplicate resource ID: ${resource.id}`
                );
            }

            byId.set(resource.id, resource);
        }

        const visited = new Set();
        const active = new Set();
        const result = [];

        const visit = id => {
            if (active.has(id)) {
                throw new DependencyError(
                    `Dependency cycle detected at ${id}.`
                );
            }

            if (visited.has(id)) {
                return;
            }

            const resource = byId.get(id);

            if (!resource) {
                throw new DependencyError(
                    `Unknown dependency: ${id}`
                );
            }

            active.add(id);

            for (const dependency of resource.dependencies.sort()) {
                if (!byId.has(dependency)) {
                    throw new DependencyError(
                        `${id} requires missing ${dependency}.`
                    );
                }

                visit(dependency);
            }

            active.delete(id);
            visited.add(id);
            result.push(resource);
        };

        for (const id of [...byId.keys()].sort()) {
            visit(id);
        }

        return result;
    }

    async inspect(resource) {
        return this.adapter.read(resource);
    }

    async reconcile(resource) {
        const previous = await this.adapter.read(resource);
        const desired = resource.toDesiredState();

        if (fingerprint(previous) === fingerprint(desired)) {
            return {
                id: resource.id,
                state: ResourceState.UNCHANGED
            };
        }

        await this.adapter.write(resource, desired);

        const record = {
            id: resource.id,
            previous,
            current: desired,
            revision: ++this.revision,
            timestamp: new Date().toISOString()
        };

        this.audit.push(record);

        this.emit("resource:changed", clone(record));

        return {
            id: resource.id,
            state: ResourceState.APPLIED
        };
    }

    async apply(resources, idempotencyKey) {
        if (
            typeof idempotencyKey !== "string" ||
            !idempotencyKey.trim() ||
            idempotencyKey.length > 200
        ) {
            throw new ValidationError("Invalid idempotency key.");
        }

        const ordered = this.sortDependencies(resources);

        this.policy.evaluate(ordered);

        const requestHash = fingerprint(
            ordered.map(resource => ({
                id: resource.id,
                type: resource.type,
                name: resource.name,
                desired: resource.desired,
                dependencies: [...resource.dependencies].sort()
            }))
        );

        const existing = this.operations.get(idempotencyKey);

        if (existing) {
            if (existing.hash !== requestHash) {
                throw new IdempotencyConflictError(
                    "Idempotency key reused with different input."
                );
            }

            return clone(existing.result);
        }

        const snapshots = new Map();
        const auditLength = this.audit.length;
        const startingRevision = this.revision;

        for (const resource of ordered) {
            snapshots.set(
                resource.id,
                await this.adapter.read(resource)
            );
        }

        const results = [];

        try {
            for (const resource of ordered) {
                const result = await this.reconcile(resource);
                results.push(result);
            }

            const operation = {
                hash: requestHash,
                result: clone(results),
                completedAt: new Date().toISOString()
            };

            this.operations.set(idempotencyKey, operation);

            this.emit("operation:completed", {
                idempotencyKey,
                results: clone(results)
            });

            return results;

        } catch (error) {
            // Restore every resource to its pre-operation snapshot.
            for (const [id, previous] of [...snapshots.entries()].reverse()) {
                await this.adapter.restore(id, previous);
            }

            this.audit.length = auditLength;
            this.revision = startingRevision;

            this.emit("operation:rolled_back", {
                idempotencyKey,
                message: error.message
            });

            throw new ConfigurationError(
                `Operation failed and was restored: ${error.message}`
            );
        }
    }

    async detectDrift(resources) {
        const report = [];

        for (const resource of resources) {
            const expected = resource.toDesiredState();
            const actual = await this.adapter.read(resource);

            if (fingerprint(expected) !== fingerprint(actual)) {
                report.push({
                    resourceId: resource.id,
                    expected,
                    actual,
                    drift: true
                });
            }
        }

        return report;
    }

    async reconcileDrift(resources, idempotencyKey) {
        return this.apply(resources, idempotencyKey);
    }
}

function createInfrastructure() {
    return [
        new Resource({
            id: "package_nginx",
            type: ResourceType.PACKAGE,
            name: "nginx",
            desired: { version: "1.26.2" }
        }),

        new Resource({
            id: "nginx_config",
            type: ResourceType.FILE,
            name: "nginx.conf",
            desired: {
                content: "worker_processes auto;\n",
                mode: "0644"
            },
            dependencies: ["package_nginx"]
        }),

        new Resource({
            id: "nginx_service",
            type: ResourceType.SERVICE,
            name: "nginx",
            desired: {
                state: "running",
                enabled: true
            },
            dependencies: [
                "package_nginx",
                "nginx_config"
            ]
        }),

        new Resource({
            id: "http_port",
            type: ResourceType.SETTING,
            name: "application.port",
            desired: { value: 8080 }
        })
    ];
}

async function runTests() {
    const adapter = new MemoryAdapter();

    const manager = new ConfigurationManager(
        adapter,
        new PolicyEngine()
    );

    const events = [];

    manager.on("resource:changed", event => {
        events.push(event.id);
    });

    const resources = createInfrastructure();

    const first = await manager.apply(
        resources,
        "deployment-001"
    );

    assert.equal(first.length, 4);
    assert.equal(manager.revision, 4);

    const repeated = await manager.apply(
        resources,
        "deployment-001"
    );

    assert.deepEqual(repeated, first);
    assert.equal(manager.revision, 4);

    await assert.rejects(
        manager.apply(
            [
                new Resource({
                    id: "different",
                    type: ResourceType.SETTING,
                    name: "different",
                    desired: { value: 1 }
                })
            ],
            "deployment-001"
        ),
        IdempotencyConflictError
    );

    // An out-of-band modification produces configuration drift.
    adapter.resources.get("nginx_service")
        .configuration.state = "stopped";

    assert.equal(
        (await manager.detectDrift(resources)).length,
        1
    );

    await manager.apply(resources, "deployment-002");

    assert.equal(
        (await manager.detectDrift(resources)).length,
        0
    );

    // Simulated write failure must restore the original state.
    const previousRevision = manager.revision;
    const previousAudit = manager.audit.length;

    adapter.failNextWrite = true;

    await assert.rejects(
        manager.apply(resources, "deployment-003"),
        ConfigurationError
    );

    assert.equal(manager.revision, previousRevision);
    assert.equal(manager.audit.length, previousAudit);

    assert.ok(events.length >= 4);

    const cycle = [
        new Resource({
            id: "a",
            type: ResourceType.SETTING,
            name: "a",
            desired: { value: 1 },
            dependencies: ["b"]
        }),
        new Resource({
            id: "b",
            type: ResourceType.SETTING,
            name: "b",
            desired: { value: 2 },
            dependencies: ["a"]
        })
    ];

    assert.throws(
        () => manager.sortDependencies(cycle),
        DependencyError
    );

    console.log("All JavaScript configuration tests passed.");
    console.log("Audit records:", manager.audit.length);
    console.log("Resource change events:", events.length);
}

runTests().catch(error => {
    console.error(error);
    process.exitCode = 1;
});
