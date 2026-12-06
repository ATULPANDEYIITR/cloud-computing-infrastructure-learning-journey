"use strict";

/*
 * Terraform Fundamentals
 * Event-driven infrastructure configuration and policy engine.
 *
 * Runtime: Node.js 18+
 * Dependencies: Node.js standard library only.
 */

const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");
const { EventEmitter } = require("node:events");

class TerraformError extends Error {
    constructor(message, code = "TERRAFORM_ERROR") {
        super(message);
        this.name = "TerraformError";
        this.code = code;
    }
}

const WorkflowState = Object.freeze({
    NEW: "NEW",
    INITIALIZED: "INITIALIZED",
    VALIDATED: "VALIDATED",
    PLANNED: "PLANNED",
    APPLIED: "APPLIED",
    DESTROYED: "DESTROYED",
    FAILED: "FAILED"
});

const ResourceAction = Object.freeze({
    CREATE: "create",
    UPDATE: "update",
    DELETE: "delete",
    NO_OP: "no-op"
});

class Variable {
    constructor(name, type, value, sensitive = false) {
        this.name = name;
        this.type = type;
        this.value = value;
        this.sensitive = sensitive;
        this.validate();
    }

    validate() {
        if (!/^[a-zA-Z_][a-zA-Z0-9_]*$/.test(this.name)) {
            throw new TerraformError(
                `Invalid variable name: ${this.name}`,
                "INVALID_VARIABLE"
            );
        }

        const validators = {
            string: value => typeof value === "string",
            number: value =>
                typeof value === "number" &&
                Number.isFinite(value),
            bool: value => typeof value === "boolean",
            list: value => Array.isArray(value),
            map: value =>
                value !== null &&
                typeof value === "object" &&
                !Array.isArray(value)
        };

        if (!validators[this.type]) {
            throw new TerraformError(
                `Unsupported variable type: ${this.type}`
            );
        }

        if (!validators[this.type](this.value)) {
            throw new TerraformError(
                `Variable ${this.name} has an invalid value`
            );
        }
    }

    getSafeValue() {
        return this.sensitive ? "[REDACTED]" : this.value;
    }
}

class ProviderRegistry {
    constructor() {
        this.providers = new Map();
    }

    register(name, version, configuration = {}) {
        if (!/^[a-z][a-z0-9_-]*$/.test(name)) {
            throw new TerraformError("Invalid provider name");
        }

        if (!/^\d+\.\d+\.\d+$/.test(version)) {
            throw new TerraformError("Invalid provider version");
        }

        if (this.providers.has(name)) {
            throw new TerraformError(
                `Provider already registered: ${name}`
            );
        }

        this.providers.set(name, Object.freeze({
            name,
            version,
            configuration: structuredClone(configuration)
        }));
    }

    get(name) {
        const provider = this.providers.get(name);

        if (!provider) {
            throw new TerraformError(
                `Provider not configured: ${name}`
            );
        }

        return provider;
    }
}

class ResourceRegistry {
    constructor(providerRegistry) {
        this.providerRegistry = providerRegistry;
        this.resources = new Map();
    }

    register(type, name, provider, attributes) {
        if (!/^[a-z][a-z0-9_]*$/.test(type)) {
            throw new TerraformError("Invalid resource type");
        }

        if (!/^[a-z][a-z0-9_]*$/.test(name)) {
            throw new TerraformError("Invalid resource name");
        }

        this.providerRegistry.get(provider);

        if (
            !attributes ||
            typeof attributes !== "object" ||
            Array.isArray(attributes)
        ) {
            throw new TerraformError("Resource attributes must be an object");
        }

        const address = `${type}.${name}`;

        if (this.resources.has(address)) {
            throw new TerraformError(
                `Duplicate resource: ${address}`
            );
        }

        this.resources.set(address, Object.freeze({
            address,
            type,
            name,
            provider,
            attributes: structuredClone(attributes)
        }));

        return address;
    }

    list() {
        return [...this.resources.values()];
    }
}

class InfrastructurePlan {
    constructor(previousState, desiredResources) {
        this.id = crypto.randomUUID();
        this.actions = [];
        this.createdAt = new Date().toISOString();

        const previous = new Map(
            previousState.map(resource => [
                resource.address,
                resource
            ])
        );

        const desired = new Map(
            desiredResources.map(resource => [
                resource.address,
                resource
            ])
        );

        for (const [address, resource] of desired) {
            const existing = previous.get(address);

            if (!existing) {
                this.actions.push({
                    address,
                    action: ResourceAction.CREATE
                });
            } else if (
                JSON.stringify(existing.attributes) !==
                JSON.stringify(resource.attributes)
            ) {
                this.actions.push({
                    address,
                    action: ResourceAction.UPDATE
                });
            } else {
                this.actions.push({
                    address,
                    action: ResourceAction.NO_OP
                });
            }
        }

        for (const address of previous.keys()) {
            if (!desired.has(address)) {
                this.actions.push({
                    address,
                    action: ResourceAction.DELETE
                });
            }
        }
    }

    summary() {
        return {
            id: this.id,
            createdAt: this.createdAt,
            actions: this.actions,
            counts: Object.fromEntries(
                Object.values(ResourceAction).map(action => [
                    action,
                    this.actions.filter(
                        item => item.action === action
                    ).length
                ])
            )
        };
    }
}

class InfrastructureWorkflow extends EventEmitter {
    constructor(providerRegistry, resourceRegistry) {
        super();

        this.providerRegistry = providerRegistry;
        this.resourceRegistry = resourceRegistry;

        this.state = WorkflowState.NEW;
        this.infrastructureState = [];
        this.plan = null;
        this.history = [];
    }

    transition(nextState) {
        const transitions = {
            NEW: ["INITIALIZED", "FAILED"],
            INITIALIZED: ["VALIDATED", "FAILED"],
            VALIDATED: ["PLANNED", "FAILED"],
            PLANNED: ["APPLIED", "FAILED"],
            APPLIED: ["PLANNED", "DESTROYED", "FAILED"],
            DESTROYED: [],
            FAILED: []
        };

        if (!transitions[this.state].includes(nextState)) {
            throw new TerraformError(
                `Invalid state transition: ${this.state} -> ${nextState}`
            );
        }

        const previous = this.state;
        this.state = nextState;

        const event = {
            previous,
            current: nextState,
            timestamp: new Date().toISOString()
        };

        this.history.push(event);
        this.emit("stateChanged", event);
    }

    initialize() {
        if (this.state !== WorkflowState.NEW) {
            throw new TerraformError("Workflow already initialized");
        }

        this.transition(WorkflowState.INITIALIZED);
        this.emit("initialized");
    }

    validate() {
        if (this.state !== WorkflowState.INITIALIZED) {
            throw new TerraformError(
                "Initialization must precede validation"
            );
        }

        if (this.providerRegistry.providers.size === 0) {
            throw new TerraformError("No providers configured");
        }

        for (const resource of this.resourceRegistry.list()) {
            this.providerRegistry.get(resource.provider);
        }

        this.transition(WorkflowState.VALIDATED);
        this.emit("validated");
    }

    createPlan() {
        if (
            ![
                WorkflowState.VALIDATED,
                WorkflowState.APPLIED
            ].includes(this.state)
        ) {
            throw new TerraformError(
                "Validation or an applied state is required"
            );
        }

        this.plan = new InfrastructurePlan(
            this.infrastructureState,
            this.resourceRegistry.list()
        );

        this.transition(WorkflowState.PLANNED);
        this.emit("planned", this.plan.summary());

        return this.plan;
    }

    applyPlan() {
        if (
            this.state !== WorkflowState.PLANNED ||
            !this.plan
        ) {
            throw new TerraformError("No executable plan exists");
        }

        const expected = new Set(
            this.plan.actions
                .filter(item => item.action !== ResourceAction.DELETE)
                .map(item => item.address)
        );

        const actual = new Set(
            this.resourceRegistry.list().map(item => item.address)
        );

        if (
            expected.size !== actual.size ||
            [...expected].some(address => !actual.has(address))
        ) {
            throw new TerraformError(
                "Configuration changed after planning"
            );
        }

        // The in-memory state is updated atomically after validation.
        this.infrastructureState = this.resourceRegistry
            .list()
            .map(resource => structuredClone(resource));

        this.transition(WorkflowState.APPLIED);
        this.emit("applied", this.plan.summary());

        return this.infrastructureState;
    }

    destroy() {
        if (this.state !== WorkflowState.APPLIED) {
            throw new TerraformError(
                "Only applied infrastructure can be destroyed"
            );
        }

        this.infrastructureState = [];
        this.transition(WorkflowState.DESTROYED);
        this.emit("destroyed");
    }

    snapshot() {
        return {
            state: this.state,
            resources: this.infrastructureState.length,
            history: structuredClone(this.history)
        };
    }
}

class TerraformConfiguration {
    constructor() {
        this.providers = new ProviderRegistry();
        this.resources = new ResourceRegistry(this.providers);
        this.variables = new Map();
        this.outputs = new Map();
    }

    addVariable(variable) {
        if (this.variables.has(variable.name)) {
            throw new TerraformError("Duplicate variable");
        }

        this.variables.set(variable.name, variable);
    }

    addOutput(name, resolver) {
        if (
            !/^[a-zA-Z_][a-zA-Z0-9_]*$/.test(name) ||
            typeof resolver !== "function"
        ) {
            throw new TerraformError("Invalid output definition");
        }

        if (this.outputs.has(name)) {
            throw new TerraformError("Duplicate output");
        }

        this.outputs.set(name, resolver);
    }

    evaluateOutputs(state) {
        const result = {};

        for (const [name, resolver] of this.outputs) {
            result[name] = resolver(state);
        }

        return result;
    }

    report() {
        return {
            providers: [...this.providers.providers.keys()],
            resources: this.resources.list(),
            variables: Object.fromEntries(
                [...this.variables].map(([name, variable]) => [
                    name,
                    variable.getSafeValue()
                ])
            ),
            outputs: [...this.outputs.keys()]
        };
    }
}

async function simulateExecution(workflow) {
    await Promise.resolve().then(() => workflow.initialize());
    await Promise.resolve().then(() => workflow.validate());

    const plan = await Promise.resolve().then(
        () => workflow.createPlan()
    );

    await Promise.resolve().then(() => workflow.applyPlan());

    return plan.summary();
}

async function runTests() {
    const configuration = new TerraformConfiguration();

    configuration.providers.register("aws", "5.82.0", {
        region: "ap-south-1"
    });

    configuration.addVariable(
        new Variable("instance_count", "number", 2)
    );

    configuration.addVariable(
        new Variable(
            "database_password",
            "string",
            "sample-secret",
            true
        )
    );

    configuration.resources.register(
        "aws_instance",
        "application",
        "aws",
        {
            ami: "ami-0123456789abcdef0",
            instance_type: "t3.micro"
        }
    );

    configuration.addOutput(
        "instance_count",
        state => state.length
    );

    const workflow = new InfrastructureWorkflow(
        configuration.providers,
        configuration.resources
    );

    const events = [];

    workflow.on("stateChanged", event => {
        events.push(event.current);
    });

    const plan = await simulateExecution(workflow);

    if (plan.counts.create !== 1) {
        throw new Error("Resource creation test failed");
    }

    if (workflow.snapshot().resources !== 1) {
        throw new Error("Infrastructure state test failed");
    }

    if (
        configuration.variables
            .get("database_password")
            .getSafeValue() !== "[REDACTED]"
    ) {
        throw new Error("Sensitive variable test failed");
    }

    const outputs = configuration.evaluateOutputs(
        workflow.infrastructureState
    );

    if (outputs.instance_count !== 1) {
        throw new Error("Output evaluation test failed");
    }

    console.log("Terraform configuration:");
    console.log(JSON.stringify(configuration.report(), null, 2));

    console.log("\nInfrastructure plan:");
    console.log(JSON.stringify(plan, null, 2));

    console.log("\nWorkflow events:");
    console.log(events.join(" -> "));

    workflow.destroy();

    console.log("\nFinal state:", workflow.snapshot().state);

    try {
        workflow.createPlan();
        throw new Error("Invalid transition was accepted");
    } catch (error) {
        if (!(error instanceof TerraformError)) {
            throw error;
        }
    }

    console.log("All JavaScript tests passed.");
}

function inspectTerraformDirectory(directory) {
    const absolute = path.resolve(directory);

    if (!fs.existsSync(absolute)) {
        throw new TerraformError("Configuration directory not found");
    }

    const files = fs.readdirSync(absolute)
        .filter(file => file.endsWith(".tf"))
        .sort();

    if (files.length === 0) {
        throw new TerraformError("No .tf files found");
    }

    return {
        directory: absolute,
        files,
        count: files.length
    };
}

async function main() {
    const command = process.argv[2] || "test";

    try {
        if (command === "test") {
            await runTests();
        } else if (command === "inspect") {
            const directory = process.argv[3] || ".";

            console.log(
                JSON.stringify(
                    inspectTerraformDirectory(directory),
                    null,
                    2
                )
            );
        } else {
            throw new TerraformError(
                "Supported commands: test, inspect"
            );
        }
    } catch (error) {
        console.error(
            `[${error.code || error.name}] ${error.message}`
        );
        process.exitCode = 1;
    }
}

if (require.main === module) {
    main();
}

module.exports = {
    Variable,
    ProviderRegistry,
    ResourceRegistry,
    InfrastructurePlan,
    InfrastructureWorkflow,
    TerraformConfiguration,
    WorkflowState,
    ResourceAction
};
