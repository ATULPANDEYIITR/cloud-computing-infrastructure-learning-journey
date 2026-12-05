"use strict";

/**
 * Infrastructure as Code Fundamentals
 *
 * Event-driven infrastructure orchestration.
 * Demonstrates declarative desired state, imperative execution,
 * asynchronous operations, policy evaluation, drift detection,
 * reproducibility, and versioned configuration.
 *
 * Runtime: Node.js 18+
 * Dependencies: Node.js standard library only.
 */

const fs = require("node:fs/promises");
const path = require("node:path");
const crypto = require("node:crypto");
const EventEmitter = require("node:events");


const ResourceType = Object.freeze({
    NETWORK: "network",
    SERVER: "server",
    DATABASE: "database",
    STORAGE: "storage"
});

const Action = Object.freeze({
    CREATE: "create",
    UPDATE: "update",
    DELETE: "delete",
    NO_CHANGE: "no_change"
});

const RunStatus = Object.freeze({
    PLANNED: "planned",
    APPLYING: "applying",
    APPLIED: "applied",
    FAILED: "failed"
});


class InfrastructureError extends Error {}

class ValidationError extends InfrastructureError {}

class ExecutionError extends InfrastructureError {}


/* =========================================================
   1. CONFIGURATION MODEL
   ========================================================= */

class InfrastructureConfiguration {

    constructor(environment, version, resources) {
        this.environment = environment;
        this.version = version;
        this.resources = structuredClone(resources);
    }

    validate() {

        const environments = new Set([
            "development",
            "staging",
            "production"
        ]);

        if (!environments.has(this.environment)) {
            throw new ValidationError("Invalid environment.");
        }

        if (!/^\d+\.\d+\.\d+$/.test(this.version)) {
            throw new ValidationError("Invalid semantic version.");
        }

        if (!Array.isArray(this.resources)) {
            throw new ValidationError("Resources must be an array.");
        }

        const identifiers = new Set();

        for (const resource of this.resources) {

            if (
                typeof resource.id !== "string" ||
                !/^[a-z][a-z0-9_-]{2,39}$/.test(resource.id)
            ) {
                throw new ValidationError("Invalid resource identifier.");
            }

            if (identifiers.has(resource.id)) {
                throw new ValidationError(
                    `Duplicate resource: ${resource.id}`
                );
            }

            identifiers.add(resource.id);

            if (!Object.values(ResourceType).includes(resource.type)) {
                throw new ValidationError("Unknown resource type.");
            }

            if (
                resource.properties === null ||
                typeof resource.properties !== "object" ||
                Array.isArray(resource.properties)
            ) {
                throw new ValidationError("Invalid resource properties.");
            }

            if (resource.type === ResourceType.SERVER) {

                const { cpu, memoryGb, networkId } = resource.properties;

                if (!Number.isInteger(cpu) || cpu < 1 || cpu > 128) {
                    throw new ValidationError("Invalid server CPU.");
                }

                if (
                    !Number.isInteger(memoryGb) ||
                    memoryGb < 1 ||
                    memoryGb > 2048
                ) {
                    throw new ValidationError("Invalid server memory.");
                }

                if (!networkId) {
                    throw new ValidationError("Network dependency required.");
                }
            }

            if (
                resource.type === ResourceType.DATABASE &&
                resource.properties.publicAccess === true
            ) {
                throw new ValidationError(
                    "Public database access is prohibited."
                );
            }

            if (
                resource.type === ResourceType.STORAGE &&
                resource.properties.publicAccess === true
            ) {
                throw new ValidationError(
                    "Public storage access is prohibited."
                );
            }
        }

        for (const resource of this.resources) {

            if (resource.type !== ResourceType.SERVER) {
                continue;
            }

            const network = this.resources.find(
                item => item.id === resource.properties.networkId
            );

            if (!network || network.type !== ResourceType.NETWORK) {
                throw new ValidationError(
                    `Missing network dependency for ${resource.id}.`
                );
            }
        }

        return true;
    }

    canonicalRepresentation() {

        return JSON.stringify({
            environment: this.environment,
            version: this.version,
            resources: [...this.resources].sort(
                (a, b) => a.id.localeCompare(b.id)
            )
        });
    }

    digest() {
        return crypto
            .createHash("sha256")
            .update(this.canonicalRepresentation())
            .digest("hex");
    }
}


/* =========================================================
   2. DECLARATIVE DESIRED STATE
   ========================================================= */

function createConfiguration() {

    return new InfrastructureConfiguration(
        "development",
        "1.0.0",
        [
            {
                id: "main-network",
                type: ResourceType.NETWORK,
                properties: {
                    cidr: "10.0.0.0/16",
                    region: "ap-south-1"
                }
            },
            {
                id: "application-server",
                type: ResourceType.SERVER,
                properties: {
                    cpu: 4,
                    memoryGb: 16,
                    networkId: "main-network",
                    region: "ap-south-1"
                }
            },
            {
                id: "application-database",
                type: ResourceType.DATABASE,
                properties: {
                    engine: "postgresql",
                    version: "18",
                    storageGb: 100,
                    publicAccess: false
                }
            },
            {
                id: "application-storage",
                type: ResourceType.STORAGE,
                properties: {
                    capacityGb: 500,
                    encryption: true,
                    publicAccess: false
                }
            }
        ]
    );
}


/* =========================================================
   3. POLICY ENGINE
   ========================================================= */

class InfrastructurePolicy {

    constructor() {
        this.rules = [
            {
                name: "encrypted-storage",
                evaluate: resource =>
                    resource.type !== ResourceType.STORAGE ||
                    resource.properties.encryption === true
            },
            {
                name: "private-database",
                evaluate: resource =>
                    resource.type !== ResourceType.DATABASE ||
                    resource.properties.publicAccess === false
            },
            {
                name: "private-storage",
                evaluate: resource =>
                    resource.type !== ResourceType.STORAGE ||
                    resource.properties.publicAccess === false
            }
        ];
    }

    evaluate(configuration) {

        const violations = [];

        for (const resource of configuration.resources) {
            for (const rule of this.rules) {

                let valid;

                try {
                    valid = rule.evaluate(resource);
                } catch {
                    valid = false;
                }

                if (!valid) {
                    violations.push({
                        resource: resource.id,
                        policy: rule.name
                    });
                }
            }
        }

        return {
            allowed: violations.length === 0,
            violations
        };
    }
}


/* =========================================================
   4. EVENT-DRIVEN PROVIDER
   ========================================================= */

class InfrastructureProvider extends EventEmitter {

    #resources = new Map();

    #failNextOperation = false;

    snapshot() {
        return structuredClone(
            Object.fromEntries(this.#resources)
        );
    }

    injectFailure() {
        this.#failNextOperation = true;
    }

    async execute(action, id, desired) {

        // Simulate asynchronous provider communication.
        await new Promise(resolve => setTimeout(resolve, 5));

        if (this.#failNextOperation) {
            this.#failNextOperation = false;
            throw new ExecutionError("Simulated provider failure.");
        }

        if (action === Action.CREATE) {

            if (this.#resources.has(id)) {
                throw new ExecutionError("Resource already exists.");
            }

            this.#resources.set(id, structuredClone(desired));
        }

        else if (action === Action.UPDATE) {

            if (!this.#resources.has(id)) {
                throw new ExecutionError("Resource does not exist.");
            }

            this.#resources.set(id, structuredClone(desired));
        }

        else if (action === Action.DELETE) {

            if (!this.#resources.has(id)) {
                throw new ExecutionError("Resource does not exist.");
            }

            this.#resources.delete(id);
        }

        else {
            throw new ExecutionError("Unsupported operation.");
        }

        this.emit("resourceChanged", {
            action,
            id,
            timestamp: new Date().toISOString()
        });
    }

    restore(snapshot) {
        this.#resources = new Map(
            Object.entries(structuredClone(snapshot))
        );
    }

    simulateExternalChange(id, properties) {

        const existing = this.#resources.get(id);

        if (!existing) {
            throw new ExecutionError("Resource not found.");
        }

        existing.properties = {
            ...existing.properties,
            ...properties
        };

        this.#resources.set(id, existing);

        this.emit("driftDetected", { id });
    }
}


/* =========================================================
   5. PLAN GENERATION
   ========================================================= */

class Planner {

    static create(configuration, actualState) {

        configuration.validate();

        const desired = new Map(
            configuration.resources.map(resource => [
                resource.id,
                {
                    type: resource.type,
                    properties: structuredClone(resource.properties)
                }
            ])
        );

        const changes = [];

        for (const [id, desiredState] of desired) {

            const current = actualState[id];

            let action;

            if (!current) {
                action = Action.CREATE;
            } else if (
                JSON.stringify(current) !== JSON.stringify(desiredState)
            ) {
                action = Action.UPDATE;
            } else {
                action = Action.NO_CHANGE;
            }

            changes.push({
                id,
                action,
                before: current ? structuredClone(current) : null,
                after: structuredClone(desiredState)
            });
        }

        for (const [id, current] of Object.entries(actualState)) {

            if (!desired.has(id)) {
                changes.push({
                    id,
                    action: Action.DELETE,
                    before: structuredClone(current),
                    after: null
                });
            }
        }

        return changes;
    }
}


/* =========================================================
   6. IMPERATIVE APPLY SERVICE
   ========================================================= */

class ApplyService {

    constructor(provider, policy) {
        this.provider = provider;
        this.policy = policy;
        this.status = RunStatus.PLANNED;
    }

    async apply(configuration, changes, approvalToken) {

        if (approvalToken !== "APPROVED") {
            throw new ExecutionError(
                "Explicit execution approval is required."
            );
        }

        const policyResult = this.policy.evaluate(configuration);

        if (!policyResult.allowed) {
            throw new ExecutionError(
                JSON.stringify(policyResult.violations)
            );
        }

        const originalState = this.provider.snapshot();

        this.status = RunStatus.APPLYING;

        try {

            // Dependencies are created before dependent resources.
            // Deletions occur after creations and updates.
            const priority = {
                [Action.CREATE]: 0,
                [Action.UPDATE]: 1,
                [Action.NO_CHANGE]: 2,
                [Action.DELETE]: 3
            };

            const ordered = [...changes].sort(
                (a, b) =>
                    priority[a.action] - priority[b.action]
            );

            for (const change of ordered) {

                if (change.action === Action.NO_CHANGE) {
                    continue;
                }

                await this.provider.execute(
                    change.action,
                    change.id,
                    change.after
                );
            }

            this.status = RunStatus.APPLIED;

            return {
                status: this.status,
                timestamp: new Date().toISOString(),
                changes: changes.length
            };

        } catch (error) {

            this.provider.restore(originalState);
            this.status = RunStatus.FAILED;

            throw new ExecutionError(
                `Apply failed; state restored: ${error.message}`
            );
        }
    }
}


/* =========================================================
   7. VERSIONED CONFIGURATION STORAGE
   ========================================================= */

class ConfigurationStore {

    constructor(directory) {
        this.directory = directory;
    }

    async save(configuration) {

        configuration.validate();

        await fs.mkdir(this.directory, {
            recursive: true
        });

        const filename = `${configuration.environment}-${configuration.version}.json`;

        const target = path.join(this.directory, filename);
        const temporary = `${target}.tmp`;

        try {
            await fs.writeFile(
                temporary,
                JSON.stringify({
                    hash: configuration.digest(),
                    configuration: JSON.parse(
                        configuration.canonicalRepresentation()
                    )
                }, null, 2),
                {
                    flag: "wx",
                    mode: 0o600
                }
            );

            await fs.rename(temporary, target);

            return target;

        } catch (error) {

            await fs.rm(temporary, { force: true });

            if (error.code === "EEXIST") {
                throw new InfrastructureError(
                    "Configuration version already exists."
                );
            }

            throw error;
        }
    }

    async load(filename) {

        const resolvedDirectory = path.resolve(this.directory);
        const resolvedFile = path.resolve(
            resolvedDirectory,
            filename
        );

        if (
            path.dirname(resolvedFile) !== resolvedDirectory ||
            path.basename(filename) !== filename
        ) {
            throw new ValidationError(
                "Invalid configuration filename."
            );
        }

        const document = JSON.parse(
            await fs.readFile(resolvedFile, "utf8")
        );

        const configuration = new InfrastructureConfiguration(
            document.configuration.environment,
            document.configuration.version,
            document.configuration.resources
        );

        configuration.validate();

        if (configuration.digest() !== document.hash) {
            throw new ValidationError(
                "Configuration integrity verification failed."
            );
        }

        return configuration;
    }
}


/* =========================================================
   8. APPLICATION WORKFLOW
   ========================================================= */

async function main() {

    console.log("INFRASTRUCTURE AS CODE ENGINE");
    console.log("========================================");

    const configuration = createConfiguration();

    configuration.validate();

    const provider = new InfrastructureProvider();
    const policy = new InfrastructurePolicy();

    provider.on("resourceChanged", event => {
        console.log(
            `EVENT ${event.action}: ${event.id}`
        );
    });

    provider.on("driftDetected", event => {
        console.log(`DRIFT EVENT: ${event.id}`);
    });

    const store = new ConfigurationStore(
        path.join(process.cwd(), "iac-versions")
    );

    const savedFile = await store.save(configuration);

    console.log("Version stored:", savedFile);
    console.log("Configuration hash:", configuration.digest());

    const policyResult = policy.evaluate(configuration);

    if (!policyResult.allowed) {
        throw new ValidationError(
            JSON.stringify(policyResult.violations)
        );
    }

    let changes = Planner.create(
        configuration,
        provider.snapshot()
    );

    console.log("\nINITIAL PLAN");

    console.table(
        changes.map(({ id, action }) => ({ id, action }))
    );

    const executor = new ApplyService(provider, policy);

    const result = await executor.apply(
        configuration,
        changes,
        "APPROVED"
    );

    console.log("\nEXECUTION RESULT");
    console.log(result);

    console.log("\nREPEATED PLAN");

    changes = Planner.create(
        configuration,
        provider.snapshot()
    );

    console.table(
        changes.map(({ id, action }) => ({ id, action }))
    );

    // Demonstrate external changes and drift correction.
    provider.simulateExternalChange(
        "application-server",
        { cpu: 8 }
    );

    console.log("\nDRIFT RECONCILIATION");

    changes = Planner.create(
        configuration,
        provider.snapshot()
    );

    console.table(
        changes.map(({ id, action }) => ({ id, action }))
    );

    await executor.apply(
        configuration,
        changes,
        "APPROVED"
    );

    console.log("\nFINAL STATE");

    console.log(
        JSON.stringify(provider.snapshot(), null, 2)
    );

    // Demonstrate execution authorization.
    try {
        await executor.apply(
            configuration,
            [],
            "INVALID"
        );
    } catch (error) {
        console.log("\nSECURITY CHECK:", error.message);
    }

    // Demonstrate provider failure and rollback.
    const beforeFailure = provider.snapshot();

    provider.injectFailure();

    const failurePlan = Planner.create(
        configuration,
        {
            ...beforeFailure,
            "obsolete-server": {
                type: ResourceType.SERVER,
                properties: {
                    cpu: 2,
                    memoryGb: 4,
                    networkId: "main-network"
                }
            }
        }
    );

    try {
        await executor.apply(
            configuration,
            failurePlan,
            "APPROVED"
        );
    } catch (error) {
        console.log("\nFAILURE HANDLED:", error.message);
    }

    console.log(
        "Current execution status:",
        executor.status
    );
}


main().catch(error => {
    console.error("FATAL ERROR:", error.message);
    process.exitCode = 1;
});
