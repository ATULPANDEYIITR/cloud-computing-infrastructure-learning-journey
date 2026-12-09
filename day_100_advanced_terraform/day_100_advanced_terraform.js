'use strict';

/*
 * Advanced Terraform Policy and Event Engine
 *
 * Node.js 18+
 *
 * Demonstrates:
 * - Dependency-aware scheduling
 * - Workspace isolation
 * - Lifecycle policy evaluation
 * - Dynamic block expansion
 * - Provisioner execution
 * - Asynchronous resource operations
 * - Event-driven state transitions
 * - Safe plan evaluation
 */

const { EventEmitter } = require('node:events');
const crypto = require('node:crypto');

class TerraformError extends Error {}
class ValidationError extends TerraformError {}
class DependencyError extends TerraformError {}
class ProvisionerError extends TerraformError {}

const ResourceStatus = Object.freeze({
    PLANNED: 'planned',
    CREATING: 'creating',
    CREATED: 'created',
    UPDATING: 'updating',
    UPDATED: 'updated',
    REPLACING: 'replacing',
    DESTROYED: 'destroyed',
    FAILED: 'failed'
});

const Action = Object.freeze({
    CREATE: 'create',
    UPDATE: 'update',
    REPLACE: 'replace',
    NO_OP: 'no-op',
    DESTROY: 'destroy'
});

function validateName(value, label) {
    if (
        typeof value !== 'string' ||
        !/^[A-Za-z_][A-Za-z0-9_-]{0,63}$/.test(value)
    ) {
        throw new ValidationError(`Invalid ${label}: ${value}`);
    }
}

function stableFingerprint(value) {
    function normalize(item) {
        if (Array.isArray(item)) {
            return item.map(normalize);
        }

        if (item && typeof item === 'object') {
            return Object.fromEntries(
                Object.keys(item)
                    .sort()
                    .map(key => [key, normalize(item[key])])
            );
        }

        if (
            typeof item === 'number' &&
            !Number.isFinite(item)
        ) {
            throw new ValidationError('Non-finite numbers are forbidden');
        }

        if (
            typeof item === 'function' ||
            typeof item === 'undefined'
        ) {
            throw new ValidationError('Unsupported attribute value');
        }

        return item;
    }

    return crypto
        .createHash('sha256')
        .update(JSON.stringify(normalize(value)))
        .digest('hex');
}

class DynamicBlock {
    constructor(name, entries, requiredFields) {
        this.name = name;
        this.entries = entries;
        this.requiredFields = new Set(requiredFields);
    }

    expand() {
        if (!Array.isArray(this.entries)) {
            throw new ValidationError('Dynamic entries must be an array');
        }

        return this.entries.map((entry, index) => {
            if (
                entry === null ||
                typeof entry !== 'object' ||
                Array.isArray(entry)
            ) {
                throw new ValidationError(
                    `Invalid dynamic entry ${index}`
                );
            }

            for (const field of this.requiredFields) {
                if (!(field in entry)) {
                    throw new ValidationError(
                        `Missing ${field} in ${this.name}[${index}]`
                    );
                }
            }

            return Object.freeze({ ...entry });
        });
    }
}

class LifecyclePolicy {
    constructor({
        createBeforeDestroy = false,
        preventDestroy = false,
        ignoreChanges = [],
        replaceTriggeredBy = []
    } = {}) {
        this.createBeforeDestroy = Boolean(createBeforeDestroy);
        this.preventDestroy = Boolean(preventDestroy);
        this.ignoreChanges = new Set(ignoreChanges);
        this.replaceTriggeredBy = new Set(replaceTriggeredBy);
    }

    evaluate(oldAttributes, desiredAttributes) {
        const keys = new Set([
            ...Object.keys(oldAttributes),
            ...Object.keys(desiredAttributes)
        ]);

        const changed = [...keys].filter(
            key =>
                stableFingerprint(oldAttributes[key]) !==
                stableFingerprint(desiredAttributes[key])
        );

        const effective = changed.filter(
            key => !this.ignoreChanges.has(key)
        );

        if (effective.length === 0) {
            return { action: Action.NO_OP, changed, effective };
        }

        const replacement = effective.some(
            key => this.replaceTriggeredBy.has(key)
        );

        return {
            action: replacement ? Action.REPLACE : Action.UPDATE,
            changed,
            effective
        };
    }
}

class Resource {
    constructor({
        name,
        type,
        attributes,
        dependencies = [],
        lifecycle = new LifecyclePolicy(),
        dynamicBlocks = [],
        provisioners = []
    }) {
        validateName(name, 'resource name');

        if (!type || typeof type !== 'string') {
            throw new ValidationError('Resource type is required');
        }

        if (
            attributes === null ||
            typeof attributes !== 'object' ||
            Array.isArray(attributes)
        ) {
            throw new ValidationError('Attributes must be an object');
        }

        this.name = name;
        this.type = type;
        this.attributes = Object.freeze({ ...attributes });
        this.dependencies = new Set(dependencies);
        this.lifecycle = lifecycle;
        this.dynamicBlocks = dynamicBlocks;
        this.provisioners = provisioners;
        this.status = ResourceStatus.PLANNED;
        this.version = 0;

        for (const block of dynamicBlocks) {
            block.expand();
        }
    }
}

class Workspace {
    constructor(name) {
        validateName(name, 'workspace name');

        this.name = name;
        this.resources = new Map();
        this.outputs = new Map();
        this.revision = 0;
        this.locked = false;
    }

    add(resource) {
        if (!(resource instanceof Resource)) {
            throw new ValidationError('Expected a Resource instance');
        }

        if (this.resources.has(resource.name)) {
            throw new ValidationError(
                `Duplicate resource: ${resource.name}`
            );
        }

        this.resources.set(resource.name, resource);

        try {
            this.topologicalOrder();
        } catch (error) {
            this.resources.delete(resource.name);
            throw error;
        }
    }

    topologicalOrder() {
        const indegree = new Map();
        const children = new Map();

        for (const name of this.resources.keys()) {
            indegree.set(name, 0);
            children.set(name, []);
        }

        for (const [name, resource] of this.resources) {
            for (const dependency of resource.dependencies) {
                if (!this.resources.has(dependency)) {
                    throw new DependencyError(
                        `${name} depends on missing resource ${dependency}`
                    );
                }

                indegree.set(name, indegree.get(name) + 1);
                children.get(dependency).push(name);
            }
        }

        const queue = [...indegree.entries()]
            .filter(([, degree]) => degree === 0)
            .map(([name]) => name)
            .sort();

        const result = [];

        while (queue.length > 0) {
            const current = queue.shift();
            result.push(current);

            for (const child of children.get(current).sort()) {
                indegree.set(child, indegree.get(child) - 1);

                if (indegree.get(child) === 0) {
                    queue.push(child);
                }
            }
        }

        if (result.length !== this.resources.size) {
            throw new DependencyError('Dependency cycle detected');
        }

        return result;
    }

    plan() {
        return this.topologicalOrder().map(name => {
            const resource = this.resources.get(name);

            return Object.freeze({
                resource: name,
                action:
                    resource.status === ResourceStatus.CREATED ||
                    resource.status === ResourceStatus.UPDATED
                        ? Action.NO_OP
                        : Action.CREATE
            });
        });
    }
}

class TerraformEngine extends EventEmitter {
    constructor() {
        super();
        this.workspaces = new Map();
        this.activeWorkspace = null;
        this.operationMutex = Promise.resolve();
        this.audit = [];
    }

    createWorkspace(name) {
        if (this.workspaces.has(name)) {
            throw new ValidationError(`Workspace exists: ${name}`);
        }

        const workspace = new Workspace(name);
        this.workspaces.set(name, workspace);
        this.record('workspace.created', name);

        return workspace;
    }

    selectWorkspace(name) {
        const workspace = this.workspaces.get(name);

        if (!workspace) {
            throw new ValidationError(`Unknown workspace: ${name}`);
        }

        this.activeWorkspace = workspace;
        this.emit('workspace.selected', { name });
    }

    current() {
        if (!this.activeWorkspace) {
            throw new TerraformError('No active workspace');
        }

        return this.activeWorkspace;
    }

    record(event, subject, details = {}) {
        const entry = Object.freeze({
            event,
            subject,
            workspace: this.activeWorkspace?.name ?? null,
            timestamp: new Date().toISOString(),
            details
        });

        this.audit.push(entry);
        this.emit('audit', entry);
    }

    async serialize(operation) {
        const previous = this.operationMutex;

        let release;
        this.operationMutex = new Promise(resolve => {
            release = resolve;
        });

        await previous;

        try {
            return await operation();
        } finally {
            release();
        }
    }

    async apply({
        provisionerExecutor = async () => {},
        concurrency = 4
    } = {}) {
        return this.serialize(async () => {
            const workspace = this.current();

            if (workspace.locked) {
                throw new TerraformError('Workspace is already locked');
            }

            if (!Number.isInteger(concurrency) || concurrency < 1) {
                throw new ValidationError('Invalid concurrency');
            }

            workspace.locked = true;

            try {
                const order = workspace.topologicalOrder();
                const completed = new Set();

                // Sequential dependency waves preserve graph ordering.
                // Independent resources in one wave execute concurrently.
                const pending = new Set(order);

                while (pending.size > 0) {
                    const ready = [...pending].filter(name => {
                        const resource = workspace.resources.get(name);

                        return [...resource.dependencies].every(
                            dependency => completed.has(dependency)
                        );
                    });

                    if (ready.length === 0) {
                        throw new DependencyError(
                            'No executable dependency wave'
                        );
                    }

                    for (
                        let offset = 0;
                        offset < ready.length;
                        offset += concurrency
                    ) {
                        const batch = ready.slice(
                            offset,
                            offset + concurrency
                        );

                        const outcomes = await Promise.allSettled(
                            batch.map(name =>
                                this.createResource(
                                    workspace.resources.get(name),
                                    provisionerExecutor
                                )
                            )
                        );

                        const failures = [];

                        outcomes.forEach((outcome, index) => {
                            const name = batch[index];

                            if (outcome.status === 'fulfilled') {
                                completed.add(name);
                                pending.delete(name);
                            } else {
                                failures.push({
                                    name,
                                    error: outcome.reason
                                });
                            }
                        });

                        if (failures.length > 0) {
                            for (const failure of failures) {
                                this.record(
                                    'resource.failed',
                                    failure.name,
                                    { message: failure.error.message }
                                );
                            }

                            throw new TerraformError(
                                `${failures.length} resource operation(s) failed`
                            );
                        }
                    }
                }

                workspace.revision++;
                this.record('apply.completed', workspace.name, {
                    revision: workspace.revision
                });
            } finally {
                workspace.locked = false;
            }
        });
    }

    async createResource(resource, provisionerExecutor) {
        if (
            resource.status === ResourceStatus.CREATED ||
            resource.status === ResourceStatus.UPDATED
        ) {
            return;
        }

        resource.status = ResourceStatus.CREATING;

        try {
            for (const provisioner of resource.provisioners) {
                if (provisioner.when === 'create') {
                    await provisionerExecutor(provisioner, resource);
                }
            }

            resource.status = ResourceStatus.CREATED;
            resource.version++;

            this.record('resource.created', resource.name);
        } catch (error) {
            resource.status = ResourceStatus.FAILED;

            throw new ProvisionerError(
                `Creation failed for ${resource.name}: ${error.message}`
            );
        }
    }

    updateResource(name, desiredAttributes) {
        const workspace = this.current();
        const resource = workspace.resources.get(name);

        if (!resource) {
            throw new ValidationError(`Unknown resource: ${name}`);
        }

        if (
            resource.status !== ResourceStatus.CREATED &&
            resource.status !== ResourceStatus.UPDATED
        ) {
            throw new TerraformError('Resource is not updateable');
        }

        const result = resource.lifecycle.evaluate(
            resource.attributes,
            desiredAttributes
        );

        if (result.action === Action.NO_OP) {
            return result;
        }

        if (
            result.action === Action.REPLACE &&
            resource.lifecycle.preventDestroy
        ) {
            throw new TerraformError(
                `prevent_destroy blocks replacement of ${name}`
            );
        }

        resource.status =
            result.action === Action.REPLACE
                ? ResourceStatus.REPLACING
                : ResourceStatus.UPDATING;

        resource.attributes = Object.freeze({
            ...desiredAttributes
        });

        resource.status =
            result.action === Action.REPLACE
                ? ResourceStatus.CREATED
                : ResourceStatus.UPDATED;

        resource.version++;

        this.record('resource.changed', name, {
            action: result.action,
            changed: result.effective
        });

        return result;
    }

    destroyResource(name) {
        const workspace = this.current();
        const resource = workspace.resources.get(name);

        if (!resource) {
            throw new ValidationError(`Unknown resource: ${name}`);
        }

        if (resource.lifecycle.preventDestroy) {
            throw new TerraformError(
                `prevent_destroy blocks deletion of ${name}`
            );
        }

        for (const candidate of workspace.resources.values()) {
            if (
                candidate.dependencies.has(name) &&
                candidate.status !== ResourceStatus.DESTROYED
            ) {
                throw new DependencyError(
                    `${candidate.name} still depends on ${name}`
                );
            }
        }

        resource.status = ResourceStatus.DESTROYED;
        this.record('resource.destroyed', name);
    }

    expandDynamicBlocks(name) {
        const resource = this.current().resources.get(name);

        if (!resource) {
            throw new ValidationError('Unknown resource');
        }

        return Object.fromEntries(
            resource.dynamicBlocks.map(block => [
                block.name,
                block.expand()
            ])
        );
    }
}

async function main() {
    const engine = new TerraformEngine();

    engine.on('audit', event => {
        console.log(
            `[AUDIT] ${event.event}: ${event.subject}`
        );
    });

    const development = engine.createWorkspace('development');
    engine.createWorkspace('production');
    engine.selectWorkspace('development');

    development.add(new Resource({
        name: 'network',
        type: 'aws_vpc',
        attributes: {
            cidr_block: '10.0.0.0/16'
        },
        lifecycle: new LifecyclePolicy({
            preventDestroy: true
        })
    }));

    development.add(new Resource({
        name: 'subnet',
        type: 'aws_subnet',
        attributes: {
            cidr_block: '10.0.1.0/24'
        },
        dependencies: ['network'],
        lifecycle: new LifecyclePolicy({
            createBeforeDestroy: true
        })
    }));

    development.add(new Resource({
        name: 'application',
        type: 'aws_instance',
        attributes: {
            instance_type: 't3.small',
            ami_id: 'ami-initial',
            monitoring: false
        },
        dependencies: ['subnet'],
        lifecycle: new LifecyclePolicy({
            ignoreChanges: ['monitoring'],
            replaceTriggeredBy: ['ami_id'],
            createBeforeDestroy: true
        }),
        dynamicBlocks: [
            new DynamicBlock(
                'ingress',
                [
                    {
                        fromPort: 443,
                        toPort: 443,
                        protocol: 'tcp'
                    },
                    {
                        fromPort: 8080,
                        toPort: 8080,
                        protocol: 'tcp'
                    }
                ],
                ['fromPort', 'toPort', 'protocol']
            )
        ],
        provisioners: [
            {
                when: 'create',
                name: 'application-bootstrap'
            }
        ]
    }));

    console.log('\nPLAN');
    console.log(development.plan());

    console.log('\nAPPLY');
    await engine.apply({
        concurrency: 2,
        provisionerExecutor: async provisioner => {
            console.log(
                `Executing provisioner: ${provisioner.name}`
            );
        }
    });

    console.log('\nDYNAMIC BLOCKS');
    console.log(engine.expandDynamicBlocks('application'));

    console.log('\nLIFECYCLE EVALUATION');
    console.log(
        engine.updateResource('application', {
            instance_type: 't3.medium',
            ami_id: 'ami-updated',
            monitoring: true
        })
    );

    console.log('\nWORKSPACE ISOLATION');
    engine.selectWorkspace('production');
    console.log(engine.current().plan());

    console.log('\nFINAL AUDIT COUNT');
    console.log(engine.audit.length);
}

main().catch(error => {
    console.error('Terraform engine failed:', error.message);
    process.exitCode = 1;
});
