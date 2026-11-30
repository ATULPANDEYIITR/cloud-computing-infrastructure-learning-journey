"use strict";

/*
 * ConfigMaps and Secrets: Event-Driven Configuration Manager
 *
 * Node.js 18+
 *
 * Demonstrates:
 * - Configuration resource management
 * - Event-driven configuration updates
 * - Environment injection
 * - Configuration validation
 * - Secret access policies
 * - Secret rotation
 * - Atomic configuration replacement
 * - Runtime configuration monitoring
 * - Failure handling
 */

const { EventEmitter } = require("node:events");
const crypto = require("node:crypto");

class ConfigurationError extends Error {}
class AuthorizationError extends ConfigurationError {}
class ValidationError extends ConfigurationError {}
class ResourceNotFoundError extends ConfigurationError {}

const ResourceType = Object.freeze({
    CONFIG_MAP: "ConfigMap",
    SECRET: "Secret"
});

const Permission = Object.freeze({
    READ: "read",
    WRITE: "write",
    DELETE: "delete"
});

class Identity {
    constructor(name, permissions = []) {
        if (!name) {
            throw new ValidationError("Identity name is required.");
        }

        this.name = name;
        this.permissions = new Set(permissions);
    }

    can(permission) {
        return this.permissions.has(permission);
    }
}

class ConfigurationResource {
    constructor({
        name,
        namespace,
        type,
        data,
        immutable = false,
        version = 1,
        labels = {}
    }) {
        if (!/^[a-z0-9]([-a-z0-9]*[a-z0-9])?$/.test(name)) {
            throw new ValidationError("Invalid resource name.");
        }

        if (!namespace || !data || typeof data !== "object") {
            throw new ValidationError("Invalid resource definition.");
        }

        if (!Object.values(ResourceType).includes(type)) {
            throw new ValidationError("Unsupported resource type.");
        }

        const entries = Object.entries(data);

        if (entries.length === 0) {
            throw new ValidationError("Resource data cannot be empty.");
        }

        for (const [key, value] of entries) {
            if (!/^[A-Za-z_][A-Za-z0-9_]*$/.test(key)) {
                throw new ValidationError(`Invalid key: ${key}`);
            }

            if (typeof value !== "string") {
                throw new ValidationError(
                    `Value for ${key} must be a string.`
                );
            }
        }

        this.name = name;
        this.namespace = namespace;
        this.type = type;
        this.data = Object.freeze({ ...data });
        this.immutable = immutable;
        this.version = version;
        this.labels = Object.freeze({ ...labels });
        Object.freeze(this);
    }

    get resourceKey() {
        return `${this.namespace}/${this.name}`;
    }

    describe() {
        const output = {};

        for (const key of Object.keys(this.data)) {
            output[key] = this.type === ResourceType.SECRET
                ? "***REDACTED***"
                : this.data[key];
        }

        return {
            name: this.name,
            namespace: this.namespace,
            type: this.type,
            version: this.version,
            immutable: this.immutable,
            data: output
        };
    }
}

class ConfigurationStore extends EventEmitter {
    constructor() {
        super();

        this.resources = new Map();
        this.audit = [];
    }

    authorize(identity, permission) {
        if (!identity.can(permission)) {
            throw new AuthorizationError(
                `${identity.name} lacks ${permission} permission.`
            );
        }
    }

    recordAudit(identity, operation, resource, result) {
        this.audit.push(Object.freeze({
            timestamp: new Date().toISOString(),
            identity: identity.name,
            operation,
            resource,
            result
        }));
    }

    create(resource, identity) {
        this.authorize(identity, Permission.WRITE);

        if (this.resources.has(resource.resourceKey)) {
            throw new ConfigurationError("Resource already exists.");
        }

        this.resources.set(resource.resourceKey, resource);

        this.recordAudit(
            identity,
            "CREATE",
            resource.resourceKey,
            "SUCCESS"
        );

        this.emit("resourceCreated", resource);

        return resource;
    }

    read(namespace, name, type, identity) {
        this.authorize(identity, Permission.READ);

        const key = `${namespace}/${name}`;
        const resource = this.resources.get(key);

        if (!resource || resource.type !== type) {
            this.recordAudit(identity, "READ", key, "NOT_FOUND");
            throw new ResourceNotFoundError(key);
        }

        this.recordAudit(identity, "READ", key, "SUCCESS");

        return resource;
    }

    update(namespace, name, data, identity) {
        this.authorize(identity, Permission.WRITE);

        const key = `${namespace}/${name}`;
        const current = this.resources.get(key);

        if (!current) {
            throw new ResourceNotFoundError(key);
        }

        if (current.immutable) {
            throw new ConfigurationError(
                "Immutable resource cannot be updated."
            );
        }

        const replacement = new ConfigurationResource({
            name: current.name,
            namespace: current.namespace,
            type: current.type,
            data,
            immutable: current.immutable,
            version: current.version + 1,
            labels: current.labels
        });

        // Replacement is atomic from the perspective of store readers.
        this.resources.set(key, replacement);

        this.recordAudit(identity, "UPDATE", key, "SUCCESS");

        this.emit("resourceUpdated", {
            previous: current,
            current: replacement
        });

        return replacement;
    }

    delete(namespace, name, identity) {
        this.authorize(identity, Permission.DELETE);

        const key = `${namespace}/${name}`;

        if (!this.resources.has(key)) {
            throw new ResourceNotFoundError(key);
        }

        this.resources.delete(key);

        this.recordAudit(identity, "DELETE", key, "SUCCESS");

        this.emit("resourceDeleted", key);
    }
}

class ConfigurationPolicy {
    constructor(requiredKeys, allowedPorts = [8080, 8443]) {
        this.requiredKeys = new Set(requiredKeys);
        this.allowedPorts = new Set(allowedPorts);
    }

    validate(configuration) {
        for (const key of this.requiredKeys) {
            if (
                !(key in configuration) ||
                configuration[key] === ""
            ) {
                throw new ValidationError(
                    `Missing required key: ${key}`
                );
            }
        }

        const port = Number(configuration.APP_PORT);

        if (
            !Number.isInteger(port) ||
            port < 1 ||
            port > 65535
        ) {
            throw new ValidationError("Invalid APP_PORT.");
        }

        if (!this.allowedPorts.has(port)) {
            throw new ValidationError(
                `Port ${port} is not permitted by policy.`
            );
        }

        if (
            configuration.DATABASE_PASSWORD !== undefined &&
            configuration.DATABASE_PASSWORD.length < 16
        ) {
            throw new ValidationError(
                "Database password must contain at least 16 characters."
            );
        }

        return true;
    }
}

class ConfigurationResolver {
    constructor(policy, defaults = {}) {
        this.policy = policy;
        this.defaults = Object.freeze({ ...defaults });
    }

    resolve({
        configMap,
        secret,
        environment = {},
        overrides = {}
    }) {
        if (configMap.type !== ResourceType.CONFIG_MAP) {
            throw new ValidationError("Expected a ConfigMap.");
        }

        if (secret && secret.type !== ResourceType.SECRET) {
            throw new ValidationError("Expected a Secret.");
        }

        // Higher-precedence sources overwrite lower-precedence sources.
        const candidate = Object.freeze({
            ...this.defaults,
            ...configMap.data,
            ...(secret ? secret.data : {}),
            ...environment,
            ...overrides
        });

        this.policy.validate(candidate);

        return candidate;
    }
}

class ApplicationRuntime extends EventEmitter {
    constructor(name, resolver) {
        super();

        this.name = name;
        this.resolver = resolver;
        this.configuration = Object.freeze({});
        this.version = 0;
    }

    reload(resources) {
        // Validation occurs before state replacement.
        const candidate = this.resolver.resolve(resources);

        const previousVersion = this.version;

        this.configuration = candidate;
        this.version++;

        this.emit("configurationReloaded", {
            application: this.name,
            previousVersion,
            currentVersion: this.version
        });

        return this.version;
    }

    get(key) {
        if (!(key in this.configuration)) {
            throw new ConfigurationError(
                `Unknown configuration key: ${key}`
            );
        }

        return this.configuration[key];
    }

    diagnostics() {
        const result = {};

        for (const [key, value] of Object.entries(this.configuration)) {
            result[key] = /PASSWORD|SECRET|TOKEN|PRIVATE_KEY/i.test(key)
                ? "***REDACTED***"
                : value;
        }

        return {
            application: this.name,
            version: this.version,
            configuration: result
        };
    }
}

class SecretRotationService {
    static generate(length = 32) {
        if (length < 16 || length > 128) {
            throw new ValidationError("Invalid password length.");
        }

        // Cryptographically secure random bytes.
        return crypto.randomBytes(length).toString("base64url").slice(
            0,
            length
        );
    }

    static fingerprint(value) {
        return crypto
            .createHash("sha256")
            .update(value)
            .digest("hex");
    }
}

async function executeConfigurationTask(task) {
    // Async boundary for integrating remote configuration providers.
    await Promise.resolve();
    return task();
}

async function main() {
    const administrator = new Identity(
        "platform-admin",
        [
            Permission.READ,
            Permission.WRITE,
            Permission.DELETE
        ]
    );

    const applicationIdentity = new Identity(
        "inventory-api",
        [Permission.READ]
    );

    const store = new ConfigurationStore();

    store.on("resourceCreated", resource => {
        console.log(`Created ${resource.resourceKey}`);
    });

    store.on("resourceUpdated", event => {
        console.log(
            `Updated ${event.current.resourceKey}: ` +
            `v${event.previous.version} -> v${event.current.version}`
        );
    });

    const configMap = new ConfigurationResource({
        name: "inventory-config",
        namespace: "production",
        type: ResourceType.CONFIG_MAP,
        data: {
            APP_PORT: "8080",
            DATABASE_HOST: "postgres.internal",
            DATABASE_NAME: "inventory",
            LOG_LEVEL: "INFO"
        }
    });

    const secret = new ConfigurationResource({
        name: "inventory-secret",
        namespace: "production",
        type: ResourceType.SECRET,
        data: {
            DATABASE_USER: "inventory_service",
            DATABASE_PASSWORD: "Initial-Inventory-Password-2026"
        }
    });

    store.create(configMap, administrator);
    store.create(secret, administrator);

    const loadedConfig = store.read(
        "production",
        "inventory-config",
        ResourceType.CONFIG_MAP,
        applicationIdentity
    );

    const loadedSecret = store.read(
        "production",
        "inventory-secret",
        ResourceType.SECRET,
        applicationIdentity
    );

    const policy = new ConfigurationPolicy([
        "APP_PORT",
        "DATABASE_HOST",
        "DATABASE_NAME",
        "DATABASE_PASSWORD"
    ]);

    const resolver = new ConfigurationResolver(
        policy,
        { LOG_LEVEL: "WARNING" }
    );

    const application = new ApplicationRuntime(
        "inventory-api",
        resolver
    );

    application.on("configurationReloaded", event => {
        console.log(
            `${event.application} reloaded: v${event.currentVersion}`
        );
    });

    await executeConfigurationTask(() => {
        application.reload({
            configMap: loadedConfig,
            secret: loadedSecret,
            environment: {
                LOG_LEVEL: "DEBUG"
            }
        });
    });

    console.log("\nINITIAL CONFIGURATION");
    console.log(JSON.stringify(application.diagnostics(), null, 2));

    console.log("\nSECRET ROTATION");

    const rotatedPassword = SecretRotationService.generate(32);

    const rotatedSecret = store.update(
        "production",
        "inventory-secret",
        {
            DATABASE_USER: "inventory_service",
            DATABASE_PASSWORD: rotatedPassword
        },
        administrator
    );

    application.reload({
        configMap: loadedConfig,
        secret: rotatedSecret
    });

    console.log(
        "Rotated credential fingerprint:",
        SecretRotationService.fingerprint(rotatedPassword).slice(0, 16)
    );

    console.log("\nVALIDATION FAILURE");

    try {
        application.reload({
            configMap: new ConfigurationResource({
                name: "invalid-config",
                namespace: "production",
                type: ResourceType.CONFIG_MAP,
                data: {
                    APP_PORT: "99999",
                    DATABASE_HOST: "localhost",
                    DATABASE_NAME: "inventory"
                }
            }),
            secret: rotatedSecret
        });
    } catch (error) {
        console.log("Rejected:", error.message);
        console.log("Previous active version:", application.version);
    }

    console.log("\nAUTHORIZATION FAILURE");

    try {
        store.update(
            "production",
            "inventory-secret",
            { DATABASE_PASSWORD: "Unauthorized-Change" },
            applicationIdentity
        );
    } catch (error) {
        console.log("Rejected:", error.message);
    }

    console.log("\nAUDIT RECORD COUNT:", store.audit.length);

    console.log("\nALL OPERATIONS COMPLETED");
}

main().catch(error => {
    console.error("Application failure:", error.message);
    process.exitCode = 1;
});
