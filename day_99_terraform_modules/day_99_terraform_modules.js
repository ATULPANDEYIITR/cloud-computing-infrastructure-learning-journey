'use strict';

/**
 * Terraform Modules
 * Event-driven module catalog, input validation, dependency resolution,
 * output propagation, and deployment policy evaluation.
 *
 * Runtime: Node.js 18+
 * No external dependencies.
 */

const { EventEmitter } = require('node:events');
const crypto = require('node:crypto');

class ModuleError extends Error {
    constructor(message, code = 'MODULE_ERROR') {
        super(message);
        this.name = 'ModuleError';
        this.code = code;
    }
}

const InputType = Object.freeze({
    STRING: 'string',
    NUMBER: 'number',
    BOOLEAN: 'bool',
    LIST: 'list',
    MAP: 'map'
});

const DeploymentState = Object.freeze({
    CREATED: 'CREATED',
    VALIDATED: 'VALIDATED',
    PLANNED: 'PLANNED',
    APPLYING: 'APPLYING',
    APPLIED: 'APPLIED',
    FAILED: 'FAILED',
    DESTROYED: 'DESTROYED'
});

class InputSchema {
    constructor({
        name,
        type,
        required = true,
        defaultValue,
        sensitive = false,
        allowedValues = [],
        minimum,
        maximum
    }) {
        if (!/^[a-z][a-z0-9_]*$/.test(name)) {
            throw new ModuleError(`Invalid input name: ${name}`);
        }

        if (!Object.values(InputType).includes(type)) {
            throw new ModuleError(`Unsupported input type: ${type}`);
        }

        this.name = name;
        this.type = type;
        this.required = required;
        this.defaultValue = defaultValue;
        this.sensitive = sensitive;
        this.allowedValues = Object.freeze([...allowedValues]);
        this.minimum = minimum;
        this.maximum = maximum;
        Object.freeze(this);
    }

    validate(value) {
        if (value === undefined || value === null) {
            if (this.required && this.defaultValue === undefined) {
                throw new ModuleError(
                    `Missing required input: ${this.name}`,
                    'MISSING_INPUT'
                );
            }

            return this.defaultValue;
        }

        const valid = {
            string: typeof value === 'string',
            number: typeof value === 'number' && Number.isFinite(value),
            bool: typeof value === 'boolean',
            list: Array.isArray(value),
            map: (
                typeof value === 'object' &&
                value !== null &&
                !Array.isArray(value)
            )
        }[this.type];

        if (!valid) {
            throw new ModuleError(
                `Input ${this.name} must be ${this.type}.`,
                'INVALID_TYPE'
            );
        }

        if (
            this.allowedValues.length > 0 &&
            !this.allowedValues.includes(value)
        ) {
            throw new ModuleError(
                `Invalid value for ${this.name}.`,
                'INVALID_VALUE'
            );
        }

        if (this.type === InputType.NUMBER) {
            if (this.minimum !== undefined && value < this.minimum) {
                throw new ModuleError(
                    `${this.name} is below its minimum.`
                );
            }

            if (this.maximum !== undefined && value > this.maximum) {
                throw new ModuleError(
                    `${this.name} exceeds its maximum.`
                );
            }
        }

        return value;
    }
}

class ModuleDefinition {
    constructor({
        name,
        version,
        source,
        description,
        inputs = [],
        outputs = [],
        dependencies = [],
        resources = []
    }) {
        if (!/^[a-z][a-z0-9_-]*$/.test(name)) {
            throw new ModuleError(`Invalid module name: ${name}`);
        }

        if (!/^\d+\.\d+\.\d+$/.test(version)) {
            throw new ModuleError(`Invalid version: ${version}`);
        }

        if (typeof source !== 'string' || !source.trim()) {
            throw new ModuleError('Module source is required.');
        }

        this.name = name;
        this.version = version;
        this.source = source;
        this.description = description;
        this.inputs = new Map(inputs.map(
            input => [input.name, input]
        ));
        this.outputs = new Map(outputs.map(
            output => [output.name, Object.freeze({ ...output })]
        ));
        this.dependencies = new Set(dependencies);
        this.resources = Object.freeze([...resources]);

        Object.freeze(this);
    }

    validateInputs(values) {
        if (
            values === null ||
            typeof values !== 'object' ||
            Array.isArray(values)
        ) {
            throw new ModuleError('Module inputs must be an object.');
        }

        const unknown = Object.keys(values).filter(
            key => !this.inputs.has(key)
        );

        if (unknown.length) {
            throw new ModuleError(
                `Unknown inputs: ${unknown.join(', ')}`
            );
        }

        const resolved = {};

        for (const [name, schema] of this.inputs) {
            const value = schema.validate(values[name]);

            if (value !== undefined) {
                resolved[name] = value;
            }
        }

        return resolved;
    }

    redact(values) {
        const result = {};

        for (const [name, value] of Object.entries(values)) {
            const schema = this.inputs.get(name);

            result[name] = schema.sensitive
                ? '[REDACTED]'
                : value;
        }

        return result;
    }
}

class ModuleCatalog {
    #modules = new Map();

    register(definition) {
        const existing = this.#modules.get(definition.name);

        if (existing && existing.version === definition.version) {
            throw new ModuleError(
                `Duplicate module version: ${definition.name}`
            );
        }

        this.#modules.set(definition.name, definition);
    }

    get(name) {
        const definition = this.#modules.get(name);

        if (!definition) {
            throw new ModuleError(`Module not found: ${name}`);
        }

        return definition;
    }

    list() {
        return [...this.#modules.values()].map(module => ({
            name: module.name,
            version: module.version,
            source: module.source
        }));
    }

    resolve(rootNames) {
        const visited = new Set();
        const active = new Set();
        const order = [];

        const visit = name => {
            if (active.has(name)) {
                throw new ModuleError(
                    `Circular dependency: ${name}`,
                    'DEPENDENCY_CYCLE'
                );
            }

            if (visited.has(name)) {
                return;
            }

            const module = this.get(name);
            active.add(name);

            for (const dependency of [...module.dependencies].sort()) {
                visit(dependency);
            }

            active.delete(name);
            visited.add(name);
            order.push(name);
        };

        for (const name of [...new Set(rootNames)].sort()) {
            visit(name);
        }

        return order;
    }
}

class Deployment {
    constructor(id, module, inputs) {
        this.id = id;
        this.module = module;
        this.inputs = Object.freeze({ ...inputs });
        this.state = DeploymentState.CREATED;
        this.outputs = Object.freeze({});
        this.createdAt = new Date().toISOString();
        this.failure = null;
    }
}

class TerraformEngine extends EventEmitter {
    #catalog;
    #deployments = new Map();
    #locks = new Set();

    constructor(catalog) {
        super();
        this.#catalog = catalog;
    }

    createDeployment(id, moduleName, rawInputs) {
        if (!/^[A-Za-z0-9_-]{1,64}$/.test(id)) {
            throw new ModuleError('Invalid deployment ID.');
        }

        if (this.#deployments.has(id)) {
            throw new ModuleError('Deployment ID already exists.');
        }

        const module = this.#catalog.get(moduleName);
        const inputs = module.validateInputs(rawInputs);

        const deployment = new Deployment(id, module, inputs);
        deployment.state = DeploymentState.VALIDATED;

        this.#deployments.set(id, deployment);

        this.emit('deployment:validated', {
            id,
            module: moduleName
        });

        return deployment;
    }

    createPlan(id) {
        const deployment = this.#get(id);

        if (deployment.state !== DeploymentState.VALIDATED) {
            throw new ModuleError(
                'Plan requires a validated deployment.'
            );
        }

        const executionOrder = this.#catalog.resolve([
            deployment.module.name
        ]);

        deployment.state = DeploymentState.PLANNED;

        const plan = Object.freeze({
            id,
            module: deployment.module.name,
            version: deployment.module.version,
            executionOrder,
            resources: deployment.module.resources,
            inputs: deployment.module.redact(deployment.inputs)
        });

        this.emit('deployment:planned', plan);

        return plan;
    }

    async apply(id, provisioner) {
        const deployment = this.#get(id);

        if (deployment.state !== DeploymentState.PLANNED) {
            throw new ModuleError(
                'Only planned deployments can be applied.'
            );
        }

        if (this.#locks.has(id)) {
            throw new ModuleError('Deployment is already running.');
        }

        if (typeof provisioner !== 'function') {
            throw new ModuleError('A provisioner function is required.');
        }

        this.#locks.add(id);
        deployment.state = DeploymentState.APPLYING;

        this.emit('deployment:applying', { id });

        try {
            // The provisioner performs external infrastructure operations.
            const outputs = await provisioner(
                deployment.module,
                { ...deployment.inputs }
            );

            if (
                outputs === null ||
                typeof outputs !== 'object' ||
                Array.isArray(outputs)
            ) {
                throw new ModuleError(
                    'Provisioner must return an output object.'
                );
            }

            const unknownOutputs = Object.keys(outputs).filter(
                key => !deployment.module.outputs.has(key)
            );

            if (unknownOutputs.length) {
                throw new ModuleError(
                    `Undeclared outputs: ${unknownOutputs.join(', ')}`
                );
            }

            for (const [name, definition] of deployment.module.outputs) {
                if (
                    definition.required !== false &&
                    !Object.hasOwn(outputs, name)
                ) {
                    throw new ModuleError(
                        `Missing declared output: ${name}`
                    );
                }
            }

            deployment.outputs = Object.freeze({ ...outputs });
            deployment.state = DeploymentState.APPLIED;

            this.emit('deployment:applied', {
                id,
                outputNames: Object.keys(outputs)
            });

            return deployment;

        } catch (error) {
            deployment.state = DeploymentState.FAILED;
            deployment.failure = error.message;

            this.emit('deployment:failed', {
                id,
                error: error.message
            });

            throw error;

        } finally {
            this.#locks.delete(id);
        }
    }

    getDeployment(id) {
        const deployment = this.#get(id);

        return {
            id: deployment.id,
            module: deployment.module.name,
            state: deployment.state,
            outputs: Object.keys(deployment.outputs),
            failure: deployment.failure
        };
    }

    #get(id) {
        const deployment = this.#deployments.get(id);

        if (!deployment) {
            throw new ModuleError(`Unknown deployment: ${id}`);
        }

        return deployment;
    }
}

function createCatalog() {
    const catalog = new ModuleCatalog();

    catalog.register(new ModuleDefinition({
        name: 'network',
        version: '1.0.0',
        source: './modules/network',
        description: 'Reusable virtual network.',
        inputs: [
            new InputSchema({
                name: 'cidr_block',
                type: InputType.STRING
            }),
            new InputSchema({
                name: 'environment',
                type: InputType.STRING,
                allowedValues: [
                    'development',
                    'staging',
                    'production'
                ]
            })
        ],
        outputs: [
            { name: 'network_id', required: true }
        ],
        resources: [
            'aws_vpc.main',
            'aws_subnet.public'
        ]
    }));

    catalog.register(new ModuleDefinition({
        name: 'database',
        version: '1.0.0',
        source: './modules/database',
        description: 'Reusable database infrastructure.',
        inputs: [
            new InputSchema({
                name: 'storage_gb',
                type: InputType.NUMBER,
                required: false,
                defaultValue: 20,
                minimum: 20,
                maximum: 1000
            }),
            new InputSchema({
                name: 'admin_password',
                type: InputType.STRING,
                sensitive: true
            })
        ],
        outputs: [
            { name: 'database_endpoint', required: true },
            { name: 'database_password', required: false }
        ],
        dependencies: ['network'],
        resources: [
            'aws_db_subnet_group.main',
            'aws_db_instance.main'
        ]
    }));

    return catalog;
}

async function main() {
    const catalog = createCatalog();
    const engine = new TerraformEngine(catalog);

    engine.on('deployment:validated', event => {
        process.stdout.write(
            `Validated ${event.id}: ${event.module}\n`
        );
    });

    engine.on('deployment:applied', event => {
        process.stdout.write(
            `Applied ${event.id}\n`
        );
    });

    engine.on('deployment:failed', event => {
        process.stderr.write(
            `Failed ${event.id}: ${event.error}\n`
        );
    });

    const deploymentId = crypto.randomUUID();

    const deployment = engine.createDeployment(
        deploymentId,
        'database',
        {
            storage_gb: 100,
            admin_password: 'Example-Secret-123!'
        }
    );

    const plan = engine.createPlan(deployment.id);

    console.log('\nExecution plan:');
    console.log(JSON.stringify(plan, null, 2));

    await engine.apply(deployment.id, async module => {
        // Simulated provisioner. It does not contact a cloud provider.
        await Promise.resolve();

        return {
            database_endpoint:
                `${module.name}.example.internal`
        };
    });

    console.log('\nDeployment state:');
    console.log(JSON.stringify(
        engine.getDeployment(deployment.id),
        null,
        2
    ));

    // Verify invalid input rejection.
    try {
        catalog.get('database').validateInputs({
            storage_gb: 10,
            admin_password: 'secret'
        });
    } catch (error) {
        console.log('\nExpected validation failure:');
        console.log(error.message);
    }
}

main().catch(error => {
    process.stderr.write(`${error.name}: ${error.message}\n`);
    process.exitCode = 1;
});
