"use strict";

/*
 * Kubernetes Scaling Policy and Event Engine
 *
 * Node.js 18+
 * No external dependencies.
 *
 * Focus:
 * - Event-driven autoscaling
 * - HPA metric aggregation
 * - VPA recommendations
 * - Cluster capacity management
 * - Resource limits
 * - Asynchronous metric collection
 * - Policy validation and concurrency protection
 */

const { EventEmitter } = require("node:events");

class ScalingError extends Error {
    constructor(message) {
        super(message);
        this.name = "ScalingError";
    }
}

function validateInteger(value, name, minimum = 0) {
    if (!Number.isSafeInteger(value) || value < minimum) {
        throw new ScalingError(`${name} must be an integer >= ${minimum}`);
    }
}

function validatePercentage(value, name) {
    if (!Number.isFinite(value) || value < 0 || value > 10000) {
        throw new ScalingError(`Invalid ${name} percentage`);
    }
}

class Resource {
    constructor(cpuMillicores, memoryMiB) {
        validateInteger(cpuMillicores, "CPU");
        validateInteger(memoryMiB, "Memory");

        this.cpuMillicores = cpuMillicores;
        this.memoryMiB = memoryMiB;

        Object.freeze(this);
    }

    fitsWithin(other) {
        return (
            this.cpuMillicores <= other.cpuMillicores &&
            this.memoryMiB <= other.memoryMiB
        );
    }

    add(other) {
        return new Resource(
            this.cpuMillicores + other.cpuMillicores,
            this.memoryMiB + other.memoryMiB
        );
    }
}

class HPA {
    constructor({
        minReplicas,
        maxReplicas,
        cpuTarget,
        memoryTarget = null
    }) {
        validateInteger(minReplicas, "Minimum replicas", 1);
        validateInteger(maxReplicas, "Maximum replicas", 1);
        validatePercentage(cpuTarget, "CPU target");

        if (maxReplicas < minReplicas || cpuTarget === 0) {
            throw new ScalingError("Invalid HPA policy");
        }

        if (memoryTarget !== null) {
            validatePercentage(memoryTarget, "Memory target");

            if (memoryTarget === 0) {
                throw new ScalingError("Memory target must be positive");
            }
        }

        this.policy = Object.freeze({
            minReplicas,
            maxReplicas,
            cpuTarget,
            memoryTarget
        });
    }

    evaluate({ replicas, cpu, memory = null }) {
        validateInteger(replicas, "Current replicas", 1);
        validatePercentage(cpu, "CPU utilization");

        const p = this.policy;

        const recommendations = [
            Math.ceil(replicas * cpu / p.cpuTarget)
        ];

        if (p.memoryTarget !== null) {
            if (memory === null) {
                throw new ScalingError("Memory metric is missing");
            }

            validatePercentage(memory, "Memory utilization");

            recommendations.push(
                Math.ceil(replicas * memory / p.memoryTarget)
            );
        }

        const desired = Math.max(...recommendations);

        return Object.freeze({
            current: replicas,
            desired: Math.max(
                p.minReplicas,
                Math.min(p.maxReplicas, desired)
            ),
            metrics: recommendations
        });
    }
}

class VPA {
    constructor({
        minCPU,
        maxCPU,
        minMemory,
        maxMemory,
        safetyFactor = 1.2
    }) {
        [
            ["Minimum CPU", minCPU],
            ["Maximum CPU", maxCPU],
            ["Minimum memory", minMemory],
            ["Maximum memory", maxMemory]
        ].forEach(([name, value]) => validateInteger(value, name, 1));

        if (
            maxCPU < minCPU ||
            maxMemory < minMemory ||
            !Number.isFinite(safetyFactor) ||
            safetyFactor < 1
        ) {
            throw new ScalingError("Invalid VPA policy");
        }

        this.policy = {
            minCPU,
            maxCPU,
            minMemory,
            maxMemory,
            safetyFactor
        };
    }

    recommend(observed) {
        validateInteger(observed.cpu, "Observed CPU");
        validateInteger(observed.memory, "Observed memory");

        const p = this.policy;

        const cpu = Math.ceil(observed.cpu * p.safetyFactor);
        const memory = Math.ceil(observed.memory * p.safetyFactor);

        return Object.freeze({
            cpu: Math.max(p.minCPU, Math.min(p.maxCPU, cpu)),
            memory: Math.max(
                p.minMemory,
                Math.min(p.maxMemory, memory)
            )
        });
    }
}

class Pod {
    constructor(id, request, limit) {
        if (!id || typeof id !== "string") {
            throw new ScalingError("Pod identifier is required");
        }

        if (!request.fitsWithin(limit)) {
            throw new ScalingError("Requests exceed resource limits");
        }

        this.id = id;
        this.request = request;
        this.limit = limit;
        this.actual = new Resource(0, 0);
        this.state = "Pending";
    }

    observe(usage) {
        this.actual = usage;

        if (usage.memoryMiB > this.limit.memoryMiB) {
            this.state = "OOMKilled";
        } else {
            this.state = "Running";
        }

        return this.state;
    }
}

class Node {
    constructor(id, capacity, allocatable) {
        if (!id || !allocatable.fitsWithin(capacity)) {
            throw new ScalingError("Invalid node configuration");
        }

        this.id = id;
        this.capacity = capacity;
        this.allocatable = allocatable;
        this.pods = new Map();
    }

    used() {
        let total = new Resource(0, 0);

        for (const pod of this.pods.values()) {
            total = total.add(pod.request);
        }

        return total;
    }

    canSchedule(pod) {
        const used = this.used();

        return (
            used.cpuMillicores + pod.request.cpuMillicores
                <= this.allocatable.cpuMillicores &&
            used.memoryMiB + pod.request.memoryMiB
                <= this.allocatable.memoryMiB
        );
    }

    schedule(pod) {
        if (!this.canSchedule(pod)) {
            return false;
        }

        this.pods.set(pod.id, pod);
        pod.state = "Running";
        return true;
    }
}

class ClusterAutoscaler {
    constructor({ minNodes, maxNodes, nodeTemplate }) {
        validateInteger(minNodes, "Minimum nodes", 1);
        validateInteger(maxNodes, "Maximum nodes", 1);

        if (maxNodes < minNodes) {
            throw new ScalingError("Invalid cluster size limits");
        }

        this.minNodes = minNodes;
        this.maxNodes = maxNodes;
        this.template = nodeTemplate;
        this.nodes = new Map();
        this.sequence = 0;
    }

    addNode() {
        if (this.nodes.size >= this.maxNodes) {
            throw new ScalingError("Cluster node limit reached");
        }

        const id = `worker-${++this.sequence}`;

        this.nodes.set(
            id,
            new Node(
                id,
                this.template.capacity,
                this.template.allocatable
            )
        );

        return id;
    }

    schedule(pod) {
        for (const node of this.nodes.values()) {
            if (node.schedule(pod)) {
                return node.id;
            }
        }

        return null;
    }

    async reconcile(pendingPods) {
        const results = [];

        for (const pod of pendingPods) {
            let nodeId = this.schedule(pod);

            if (!nodeId && this.nodes.size < this.maxNodes) {
                this.addNode();
                nodeId = this.schedule(pod);
            }

            results.push({
                pod: pod.id,
                node: nodeId,
                state: nodeId ? "Scheduled" : "Unschedulable"
            });
        }

        return results;
    }
}

class KubernetesScalingController extends EventEmitter {
    constructor({ hpa, vpa, autoscaler }) {
        super();

        this.hpa = hpa;
        this.vpa = vpa;
        this.autoscaler = autoscaler;
        this.replicas = hpa.policy.minReplicas;
        this.reconciling = false;
        this.generation = 0;
    }

    async collectMetrics(provider) {
        if (typeof provider !== "function") {
            throw new ScalingError("Metrics provider must be a function");
        }

        const metrics = await provider();

        if (!metrics || !Number.isFinite(metrics.cpu)) {
            throw new ScalingError("Invalid metrics response");
        }

        return metrics;
    }

    async reconcile(metricsProvider, workloadFactory) {
        if (this.reconciling) {
            throw new ScalingError("Reconciliation already in progress");
        }

        this.reconciling = true;

        try {
            const metrics = await this.collectMetrics(metricsProvider);

            const recommendation = this.hpa.evaluate({
                replicas: this.replicas,
                cpu: metrics.cpu,
                memory: metrics.memory
            });

            const previous = this.replicas;
            this.replicas = recommendation.desired;

            this.generation++;

            this.emit("replicasChanged", {
                previous,
                current: this.replicas,
                generation: this.generation
            });

            const pods = workloadFactory(this.replicas);

            const scheduling = await this.autoscaler.reconcile(pods);

            const unscheduled = scheduling.filter(
                result => result.state === "Unschedulable"
            );

            this.emit("reconciled", {
                replicas: this.replicas,
                unscheduled: unscheduled.length
            });

            return {
                recommendation,
                scheduling,
                unscheduled: unscheduled.length
            };
        } finally {
            this.reconciling = false;
        }
    }

    verticalRecommendation(usage) {
        return this.vpa.recommend(usage);
    }
}

async function main() {
    const hpa = new HPA({
        minReplicas: 2,
        maxReplicas: 10,
        cpuTarget: 60,
        memoryTarget: 75
    });

    const vpa = new VPA({
        minCPU: 100,
        maxCPU: 2000,
        minMemory: 128,
        maxMemory: 4096,
        safetyFactor: 1.2
    });

    const template = {
        capacity: new Resource(4000, 8192),
        allocatable: new Resource(3500, 7168)
    };

    const autoscaler = new ClusterAutoscaler({
        minNodes: 1,
        maxNodes: 5,
        nodeTemplate: template
    });

    autoscaler.addNode();

    const controller = new KubernetesScalingController({
        hpa,
        vpa,
        autoscaler
    });

    controller.on("replicasChanged", event => {
        console.log("HPA event:", event);
    });

    controller.on("reconciled", event => {
        console.log("Cluster event:", event);
    });

    const resourceRequest = new Resource(250, 256);
    const resourceLimit = new Resource(1000, 512);

    const workloadFactory = count =>
        Array.from({ length: count }, (_, index) =>
            new Pod(
                `api-${index + 1}`,
                resourceRequest,
                resourceLimit
            )
        );

    const result = await controller.reconcile(
        async () => ({
            cpu: 90,
            memory: 80
        }),
        workloadFactory
    );

    console.log("\nHPA recommendation:", result.recommendation);
    console.log("Scheduling results:", result.scheduling);

    console.log(
        "\nVPA recommendation:",
        controller.verticalRecommendation({
            cpu: 450,
            memory: 700
        })
    );

    const limitedPod = new Pod(
        "batch-worker",
        new Resource(500, 256),
        new Resource(1000, 512)
    );

    console.log(
        "\nMemory limit enforcement:",
        limitedPod.observe(new Resource(700, 768))
    );

    console.log("\nCluster nodes:", autoscaler.nodes.size);

    try {
        hpa.evaluate({
            replicas: 3,
            cpu: -10,
            memory: 50
        });
    } catch (error) {
        console.log("Expected validation failure:", error.message);
    }

    try {
        new Resource(1000, 1024).fitsWithin(
            new Resource(500, 512)
        );
    } catch (error) {
        console.log(error.message);
    }
}

main().catch(error => {
    console.error("Scaling controller failure:", error.message);
    process.exitCode = 1;
});
