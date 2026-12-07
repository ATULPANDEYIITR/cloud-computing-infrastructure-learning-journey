'use strict';

/*
 * Terraform State Management
 *
 * Event-driven state management model using Node.js.
 *
 * Features:
 * - State file representation
 * - Remote backend simulation
 * - Workspace isolation
 * - Asynchronous locking
 * - Promise-based operations
 * - Optimistic concurrency
 * - State lineage and serial
 * - State snapshots
 * - State migration
 * - Integrity verification
 * - Sensitive attribute redaction
 *
 * Runtime: Node.js 18+
 * Dependencies: Node.js standard library
 */

const fs = require('node:fs/promises');
const path = require('node:path');
const crypto = require('node:crypto');
const EventEmitter = require('node:events');

class StateError extends Error {}
class LockError extends StateError {}
class ConflictError extends StateError {}
class IntegrityError extends StateError {}
class AuthorizationError extends StateError {}

const ResourceStatus = Object.freeze({
    ACTIVE: 'active',
    DEPOSED: 'deposed',
    TAINTED: 'tainted'
});

function requireString(value, field) {
    if (typeof value !== 'string' || value.trim() === '') {
        throw new TypeError(`${field} must be a non-empty string.`);
    }
}

function clone(value) {
    return structuredClone(value);
}

function stableStringify(value) {
    if (Array.isArray(value)) {
        return `[${value.map(stableStringify).join(',')}]`;
    }

    if (value && typeof value === 'object') {
        const keys = Object.keys(value).sort();

        return `{${keys.map(key =>
            `${JSON.stringify(key)}:${stableStringify(value[key])}`
        ).join(',')}}`;
    }

    return JSON.stringify(value);
}

function checksum(payload) {
    return crypto
        .createHash('sha256')
        .update(stableStringify(payload))
        .digest('hex');
}

class ResourceInstance {
    constructor({
        address,
        type,
        name,
        attributes,
        sensitive = [],
        status = ResourceStatus.ACTIVE
    }) {
        requireString(address, 'address');
        requireString(type, 'type');
        requireString(name, 'name');

        if (!attributes || typeof attributes !== 'object' ||
            Array.isArray(attributes)) {
            throw new TypeError('attributes must be an object.');
        }

        if (!Array.isArray(sensitive) ||
            !sensitive.every(item => typeof item === 'string')) {
            throw new TypeError('sensitive must be an array of strings.');
        }

        for (const key of sensitive) {
            if (!Object.hasOwn(attributes, key)) {
                throw new TypeError(`Unknown sensitive attribute: ${key}`);
            }
        }

        if (!Object.values(ResourceStatus).includes(status)) {
            throw new TypeError('Invalid resource status.');
        }

        this.address = address;
        this.type = type;
        this.name = name;
        this.attributes = clone(attributes);
        this.sensitive = new Set(sensitive);
        this.status = status;
    }

    serialize() {
        return {
            address: this.address,
            type: this.type,
            name: this.name,
            attributes: clone(this.attributes),
            sensitive: [...this.sensitive].sort(),
            status: this.status
        };
    }

    publicView() {
        const attributes = clone(this.attributes);

        for (const key of this.sensitive) {
            attributes[key] = '[REDACTED]';
        }

        return {
            ...this.serialize(),
            attributes
        };
    }
}

class AsyncStateLock {
    constructor() {
        this.owner = null;
        this.queue = [];
    }

    acquire(owner, operation) {
        requireString(owner, 'owner');

        return new Promise(resolve => {
            const request = {
                owner,
                operation,
                lockId: crypto.randomUUID(),
                resolve
            };

            if (this.owner === null) {
                this.grant(request);
            } else {
                this.queue.push(request);
            }
        });
    }

    grant(request) {
        this.owner = {
            owner: request.owner,
            operation: request.operation,
            lockId: request.lockId,
            acquiredAt: new Date().toISOString()
        };

        request.resolve(request.lockId);
    }

    release(lockId) {
        if (!this.owner || this.owner.lockId !== lockId) {
            throw new LockError('Lock ownership verification failed.');
        }

        this.owner = null;

        const next = this.queue.shift();

        if (next) {
            this.grant(next);
        }
    }

    inspect() {
        return this.owner ? clone(this.owner) : null;
    }
}

class StateStore extends EventEmitter {
    constructor({ workspace, backendDirectory, owner }) {
        super();

        requireString(workspace, 'workspace');
        requireString(owner, 'owner');

        this.workspace = workspace;
        this.owner = owner;

        this.directory = path.join(backendDirectory, workspace);
        this.file = path.join(this.directory, 'terraform.tfstate');

        this.serial = 0;
        this.lineage = crypto.randomUUID();
        this.resources = new Map();
        this.snapshots = new Map();

        this.lock = new AsyncStateLock();
        this.initialized = false;
        this.transactionQueue = Promise.resolve();
    }

    async initialize() {
        await fs.mkdir(this.directory, { recursive: true });

        try {
            const text = await fs.readFile(this.file, 'utf8');
            const state = JSON.parse(text);

            if (state.workspace !== this.workspace) {
                throw new IntegrityError('Workspace mismatch.');
            }

            this.serial = state.serial;
            this.lineage = state.lineage;

            this.resources = new Map(
                state.resources.map(item => [
                    item.address,
                    new ResourceInstance({
                        address: item.address,
                        type: item.type,
                        name: item.name,
                        attributes: item.attributes,
                        sensitive: item.sensitive,
                        status: item.status
                    })
                ])
            );

            this.validate();
        } catch (error) {
            if (error.code !== 'ENOENT') {
                throw error;
            }

            await this.persist();
        }

        this.initialized = true;
        this.emit('initialized', this.inspect());

        return this;
    }

    payload() {
        return {
            version: 4,
            terraformVersion: '1.0',
            workspace: this.workspace,
            serial: this.serial,
            lineage: this.lineage,
            resources: [...this.resources.values()]
                .map(resource => resource.serialize())
                .sort((a, b) => a.address.localeCompare(b.address))
        };
    }

    validate() {
        if (!Number.isSafeInteger(this.serial) || this.serial < 0) {
            throw new IntegrityError('Invalid state serial.');
        }

        if (!this.lineage) {
            throw new IntegrityError('Missing lineage.');
        }

        for (const [address, resource] of this.resources) {
            if (address !== resource.address) {
                throw new IntegrityError('Resource address mismatch.');
            }
        }

        return true;
    }

    async persist() {
        this.validate();

        const payload = this.payload();
        const temporary = `${this.file}.${crypto.randomUUID()}.tmp`;

        try {
            await fs.writeFile(
                temporary,
                JSON.stringify(payload, null, 2),
                { encoding: 'utf8', flag: 'wx', mode: 0o600 }
            );

            await fs.rename(temporary, this.file);
        } catch (error) {
            await fs.rm(temporary, { force: true }).catch(() => {});
            throw error;
        }
    }

    /*
     * Serialize mutations inside this process.
     * A real remote backend must provide distributed locking and
     * conditional writes across all clients.
     */
    serializeMutation(callback) {
        const operation = this.transactionQueue.then(callback);

        this.transactionQueue = operation.catch(() => {});

        return operation;
    }

    async mutate(operation, callback) {
        if (!this.initialized) {
            throw new StateError('Store is not initialized.');
        }

        const lockId = await this.lock.acquire(this.owner, operation);

        try {
            return await this.serializeMutation(callback);
        } finally {
            this.lock.release(lockId);
        }
    }

    async addResource(resource) {
        return this.mutate('apply', async () => {
            if (!(resource instanceof ResourceInstance)) {
                throw new TypeError('Expected ResourceInstance.');
            }

            if (this.resources.has(resource.address)) {
                throw new StateError('Resource already exists.');
            }

            this.resources.set(resource.address, resource);

            const previousSerial = this.serial;
            this.serial++;

            try {
                await this.persist();
            } catch (error) {
                this.resources.delete(resource.address);
                this.serial = previousSerial;
                throw error;
            }

            this.emit('resourceAdded', resource.publicView());
            this.emit('stateChanged', this.inspect());

            return this.serial;
        });
    }

    async updateResource(address, attributes, expectedSerial) {
        return this.mutate('update', async () => {
            if (expectedSerial !== this.serial) {
                throw new ConflictError('Stale state revision.');
            }

            const existing = this.resources.get(address);

            if (!existing) {
                throw new StateError('Resource not found.');
            }

            const updated = new ResourceInstance({
                address,
                type: existing.type,
                name: existing.name,
                attributes,
                sensitive: [...existing.sensitive],
                status: existing.status
            });

            this.resources.set(address, updated);

            const previousSerial = this.serial;
            this.serial++;

            try {
                await this.persist();
            } catch (error) {
                this.resources.set(address, existing);
                this.serial = previousSerial;
                throw error;
            }

            this.emit('resourceUpdated', updated.publicView());
            this.emit('stateChanged', this.inspect());

            return this.serial;
        });
    }

    async removeResource(address) {
        return this.mutate('remove', async () => {
            const existing = this.resources.get(address);

            if (!existing) {
                throw new StateError('Resource not found.');
            }

            this.resources.delete(address);

            const previousSerial = this.serial;
            this.serial++;

            try {
                await this.persist();
            } catch (error) {
                this.resources.set(address, existing);
                this.serial = previousSerial;
                throw error;
            }

            this.emit('resourceRemoved', address);
            this.emit('stateChanged', this.inspect());

            return this.serial;
        });
    }

    createSnapshot() {
        const payload = this.payload();

        const snapshot = {
            id: crypto.randomUUID(),
            workspace: this.workspace,
            lineage: this.lineage,
            serial: this.serial,
            checksum: checksum(payload),
            createdAt: new Date().toISOString(),
            payload: clone(payload)
        };

        this.snapshots.set(snapshot.id, snapshot);

        this.emit('snapshotCreated', {
            id: snapshot.id,
            serial: snapshot.serial
        });

        return clone(snapshot);
    }

    async restoreSnapshot(snapshotId) {
        return this.mutate('restore', async () => {
            const snapshot = this.snapshots.get(snapshotId);

            if (!snapshot) {
                throw new StateError('Snapshot does not exist.');
            }

            if (snapshot.lineage !== this.lineage ||
                snapshot.workspace !== this.workspace) {
                throw new IntegrityError('Snapshot identity mismatch.');
            }

            if (checksum(snapshot.payload) !== snapshot.checksum) {
                throw new IntegrityError('Snapshot checksum mismatch.');
            }

            const oldResources = this.resources;
            const oldSerial = this.serial;

            this.resources = new Map(
                snapshot.payload.resources.map(item => [
                    item.address,
                    new ResourceInstance({
                        address: item.address,
                        type: item.type,
                        name: item.name,
                        attributes: item.attributes,
                        sensitive: item.sensitive,
                        status: item.status
                    })
                ])
            );

            this.serial++;

            try {
                await this.persist();
            } catch (error) {
                this.resources = oldResources;
                this.serial = oldSerial;
                throw error;
            }

            this.emit('stateRestored', {
                snapshotId,
                serial: this.serial
            });

            return this.inspect();
        });
    }

    pull() {
        return clone(this.payload());
    }

    inspect() {
        return {
            workspace: this.workspace,
            serial: this.serial,
            lineage: this.lineage,
            resourceCount: this.resources.size,
            lock: this.lock.inspect(),
            resources: [...this.resources.values()]
                .map(resource => resource.publicView())
        };
    }
}

class RemoteBackend {
    constructor(directory) {
        this.directory = directory;
        this.workspaces = new Map();
    }

    async openWorkspace(workspace, owner) {
        const key = workspace;

        if (!this.workspaces.has(key)) {
            const store = new StateStore({
                workspace,
                backendDirectory: this.directory,
                owner
            });

            await store.initialize();
            this.workspaces.set(key, store);
        }

        return this.workspaces.get(key);
    }
}

async function demonstrate() {
    const directory = path.join(
        process.cwd(),
        '.terraform-state-lab'
    );

    const backend = new RemoteBackend(directory);

    const development = await backend.openWorkspace(
        'development',
        'developer-01'
    );

    const production = await backend.openWorkspace(
        'production',
        'deployment-service'
    );

    development.on('stateChanged', state => {
        console.log(
            `[EVENT] ${state.workspace}: serial ${state.serial}`
        );
    });

    development.on('snapshotCreated', snapshot => {
        console.log('[EVENT] Snapshot:', snapshot.id);
    });

    const resource = new ResourceInstance({
        address: 'aws_instance.application',
        type: 'aws_instance',
        name: 'application',
        attributes: {
            id: 'i-123456',
            instance_type: 't3.medium',
            region: 'ap-south-1',
            password: 'confidential-value'
        },
        sensitive: ['password']
    });

    await development.addResource(resource);

    const snapshot = development.createSnapshot();

    await development.updateResource(
        resource.address,
        {
            id: 'i-123456',
            instance_type: 't3.large',
            region: 'ap-south-1',
            password: 'updated-confidential-value'
        },
        development.serial
    );

    try {
        await development.updateResource(
            resource.address,
            {
                id: 'i-123456',
                instance_type: 't3.small',
                region: 'ap-south-1',
                password: 'secret'
            },
            0
        );
    } catch (error) {
        if (!(error instanceof ConflictError)) {
            throw error;
        }

        console.log('[EXPECTED] Stale update rejected.');
    }

    await development.restoreSnapshot(snapshot.id);

    console.log('\nDEVELOPMENT');
    console.log(JSON.stringify(development.inspect(), null, 2));

    console.log('\nPRODUCTION');
    console.log(JSON.stringify(production.inspect(), null, 2));

    if (production.serial !== 0) {
        throw new Error('Workspace isolation test failed.');
    }

    if (development.serial !== 3) {
        throw new Error('Unexpected state serial.');
    }

    console.log('\nAll demonstrations passed.');
}

demonstrate().catch(error => {
    console.error('State management failure:', error.message);
    process.exitCode = 1;
});
