"use strict";

/*
 * Kubernetes Multi-Service Application
 * Event-driven deployment controller and policy evaluator.
 *
 * Runtime: Node.js 20+
 * Dependencies: Node.js standard library only.
 */

const EventEmitter = require("node:events");
const crypto = require("node:crypto");

class KubernetesError extends Error {
    constructor(message) {
        super(message);
        this.name = "KubernetesError";
    }
}

const PodPhase = Object.freeze({
    PENDING: "Pending",
    RUNNING: "Running",
    FAILED: "Failed",
    TERMINATED: "Terminated"
});

const ServiceType = Object.freeze({
    CLUSTER_IP: "ClusterIP",
    NODE_PORT: "NodePort",
    LOAD_BALANCER: "LoadBalancer"
});

function validateName(value, field) {
    if (
        typeof value !== "string" ||
        !/^[a-z0-9]([-a-z0-9]*[a-z0-9])?$/.test(value) ||
        value.length > 63
    ) {
        throw new KubernetesError(`Invalid ${field}: ${value}`);
    }
}

function validatePort(port) {
    if (!Number.isInteger(port) || port < 1 || port > 65535) {
        throw new KubernetesError("Port must be between 1 and 65535.");
    }
}

function validateResources(resources) {
    const fields = [
        "cpuRequest",
        "memoryRequest",
        "cpuLimit",
        "memoryLimit"
    ];

    for (const field of fields) {
        if (!Number.isFinite(resources[field]) || resources[field] <= 0) {
            throw new KubernetesError(`Invalid resource: ${field}`);
        }
    }

    if (resources.cpuRequest > resources.cpuLimit) {
        throw new KubernetesError("CPU request exceeds limit.");
    }

    if (resources.memoryRequest > resources.memoryLimit) {
        throw new KubernetesError("Memory request exceeds limit.");
    }
}

class Deployment {
    constructor(name, image, port, resources, replicas) {
        validateName(name, "deployment name");
        validatePort(port);
        validateResources(resources);

        if (!image || image.endsWith(":latest")) {
            if (!image) {
                throw new KubernetesError("Container image is required.");
            }
            console.warn(`Warning: ${name} uses a mutable latest image tag.`);
        }

        if (!Number.isInteger(replicas) || replicas < 1) {
            throw new KubernetesError("Replicas must be positive.");
        }

        this.name = name;
        this.image = image;
        this.port = port;
        this.resources = Object.freeze({ ...resources });
        this.desiredReplicas = replicas;
        this.pods = new Map();
        this.sequence = 0;

        for (let i = 0; i < replicas; i++) {
            this.createPod();
        }
    }

    createPod() {
        const id = `${this.name}-${++this.sequence}`;

        const pod = {
            id,
            phase: PodPhase.RUNNING,
            ready: true,
            restarts: 0,
            createdAt: new Date().toISOString()
        };

        this.pods.set(id, pod);
        return pod;
    }

    getReadyPods() {
        return [...this.pods.values()].filter(
            pod => pod.phase === PodPhase.RUNNING && pod.ready
        );
    }

    scale(replicas) {
        if (!Number.isInteger(replicas) || replicas < 1) {
            throw new KubernetesError("Invalid replica count.");
        }

        this.desiredReplicas = replicas;

        while (this.pods.size < replicas) {
            this.createPod();
        }

        if (this.pods.size > replicas) {
            const removeCount = this.pods.size - replicas;

            const removable = [...this.pods.values()]
                .reverse()
                .slice(0, removeCount);

            for (const pod of removable) {
                pod.phase = PodPhase.TERMINATED;
                this.pods.delete(pod.id);
            }
        }
    }

    failPod(id) {
        const pod = this.pods.get(id);

        if (!pod) {
            throw new KubernetesError(`Unknown pod: ${id}`);
        }

        pod.phase = PodPhase.FAILED;
        pod.ready = false;
        pod.restarts++;
    }

    reconcile() {
        for (const [id, pod] of this.pods) {
            if (pod.phase === PodPhase.FAILED) {
                this.pods.delete(id);
            }
        }

        while (this.pods.size < this.desiredReplicas) {
            this.createPod();
        }
    }

    snapshot() {
        return {
            name: this.name,
            image: this.image,
            desiredReplicas: this.desiredReplicas,
            readyReplicas: this.getReadyPods().length,
            pods: [...this.pods.values()].map(pod => ({ ...pod }))
        };
    }
}

class Service {
    constructor(name, deploymentName, port, targetPort, type) {
        validateName(name, "service name");
        validateName(deploymentName, "deployment name");
        validatePort(port);
        validatePort(targetPort);

        if (!Object.values(ServiceType).includes(type)) {
            throw new KubernetesError("Unsupported service type.");
        }

        this.name = name;
        this.deploymentName = deploymentName;
        this.port = port;
        this.targetPort = targetPort;
        this.type = type;
    }
}

class SecretStore {
    #secrets = new Map();

    create(name, values) {
        validateName(name, "secret name");

        if (!values || typeof values !== "object") {
            throw new KubernetesError("Secret values must be an object.");
        }

        const entries = Object.entries(values);

        if (entries.length === 0) {
            throw new KubernetesError("Secret cannot be empty.");
        }

        for (const [key, value] of entries) {
            if (!key || typeof value !== "string" || !value) {
                throw new KubernetesError("Invalid secret entry.");
            }
        }

        this.#secrets.set(name, new Map(entries));
    }

    get(name, key) {
        const secret = this.#secrets.get(name);

        if (!secret || !secret.has(key)) {
            throw new KubernetesError("Secret key not found.");
        }

        return secret.get(key);
    }

    inspect(name) {
        const secret = this.#secrets.get(name);

        if (!secret) {
            throw new KubernetesError("Unknown secret.");
        }

        return Object.fromEntries(
            [...secret.keys()].map(key => [key, "********"])
        );
    }
}

class StorageManager {
    constructor() {
        this.claims = new Map();
    }

    createClaim(name, sizeGi, accessMode, storageClass) {
        validateName(name, "PVC name");

        if (!Number.isInteger(sizeGi) || sizeGi < 1) {
            throw new KubernetesError("Invalid storage capacity.");
        }

        const allowed = [
            "ReadWriteOnce",
            "ReadOnlyMany",
            "ReadWriteMany"
        ];

        if (!allowed.includes(accessMode)) {
            throw new KubernetesError("Unsupported access mode.");
        }

        if (this.claims.has(name)) {
            throw new KubernetesError("PVC already exists.");
        }

        this.claims.set(name, {
            name,
            sizeGi,
            accessMode,
            storageClass,
            status: "Bound"
        });
    }
}

class IngressController {
    constructor() {
        this.routes = new Map();
    }

    register(hostname, path, serviceName, servicePort) {
        if (!hostname || !path.startsWith("/")) {
            throw new KubernetesError("Invalid ingress route.");
        }

        validateName(serviceName, "service name");
        validatePort(servicePort);

        const key = `${hostname}${path}`;

        if (this.routes.has(key)) {
            throw new KubernetesError("Duplicate ingress route.");
        }

        this.routes.set(key, {
            hostname,
            path,
            serviceName,
            servicePort
        });
    }

    resolve(hostname, requestPath) {
        // Longest-prefix matching selects the most specific path.
        const candidates = [...this.routes.values()]
            .filter(route =>
                route.hostname === hostname &&
                (
                    requestPath === route.path ||
                    route.path === "/" ||
                    requestPath.startsWith(route.path + "/")
                )
            )
            .sort((a, b) => b.path.length - a.path.length);

        return candidates[0] || null;
    }
}

class HorizontalPodAutoscaler {
    constructor(name, deploymentName, min, max, targetCPU) {
        validateName(name, "HPA name");

        if (
            !Number.isInteger(min) ||
            !Number.isInteger(max) ||
            min < 1 ||
            max < min ||
            targetCPU < 1 ||
            targetCPU > 100
        ) {
            throw new KubernetesError("Invalid autoscaler policy.");
        }

        this.name = name;
        this.deploymentName = deploymentName;
        this.min = min;
        this.max = max;
        this.targetCPU = targetCPU;
    }

    desiredReplicas(current, observedCPU) {
        if (
            current < 1 ||
            !Number.isFinite(observedCPU) ||
            observedCPU < 0
        ) {
            throw new KubernetesError("Invalid scaling metrics.");
        }

        const desired = Math.ceil(
            current * observedCPU / this.targetCPU
        );

        return Math.max(this.min, Math.min(this.max, desired));
    }
}

class KubernetesApplication extends EventEmitter {
    constructor(namespace) {
        super();

        validateName(namespace, "namespace");

        this.namespace = namespace;
        this.deployments = new Map();
        this.services = new Map();
        this.secrets = new SecretStore();
        this.storage = new StorageManager();
        this.ingress = new IngressController();
        this.autoscalers = new Map();
    }

    addDeployment(deployment) {
        if (this.deployments.has(deployment.name)) {
            throw new KubernetesError("Duplicate deployment.");
        }

        this.deployments.set(deployment.name, deployment);

        this.emit("deployment.created", deployment.snapshot());
    }

    addService(service) {
        if (!this.deployments.has(service.deploymentName)) {
            throw new KubernetesError("Service selector has no deployment.");
        }

        if (this.services.has(service.name)) {
            throw new KubernetesError("Duplicate service.");
        }

        this.services.set(service.name, service);
        this.emit("service.created", { name: service.name });
    }

    addIngress(hostname, path, serviceName, servicePort) {
        const service = this.services.get(serviceName);

        if (!service || service.port !== servicePort) {
            throw new KubernetesError("Invalid ingress service reference.");
        }

        this.ingress.register(
            hostname,
            path,
            serviceName,
            servicePort
        );

        this.emit("ingress.created", { hostname, path, serviceName });
    }

    addAutoscaler(scaler) {
        if (!this.deployments.has(scaler.deploymentName)) {
            throw new KubernetesError("Autoscaler deployment not found.");
        }

        this.autoscalers.set(scaler.name, scaler);
    }

    async scaleFromMetrics(name, observedCPU) {
        const scaler = this.autoscalers.get(name);

        if (!scaler) {
            throw new KubernetesError("Unknown autoscaler.");
        }

        const deployment = this.deployments.get(scaler.deploymentName);

        const desired = scaler.desiredReplicas(
            deployment.pods.size,
            observedCPU
        );

        deployment.scale(desired);

        this.emit("deployment.scaled", {
            name: deployment.name,
            replicas: desired,
            observedCPU
        });

        return desired;
    }

    simulateFailure(deploymentName, podId) {
        const deployment = this.deployments.get(deploymentName);

        if (!deployment) {
            throw new KubernetesError("Deployment not found.");
        }

        deployment.failPod(podId);

        this.emit("pod.failed", {
            deploymentName,
            podId
        });

        deployment.reconcile();

        this.emit("deployment.reconciled", deployment.snapshot());
    }

    getReport() {
        return {
            namespace: this.namespace,
            deployments: [...this.deployments.values()].map(
                deployment => deployment.snapshot()
            ),
            services: [...this.services.values()],
            storage: [...this.storage.claims.values()],
            ingress: [...this.ingress.routes.values()]
        };
    }
}

async function main() {
    const app = new KubernetesApplication("production");

    const logEvent = event => payload => {
        console.log(`[EVENT] ${event}`, payload);
    };

    for (const event of [
        "deployment.created",
        "service.created",
        "deployment.scaled",
        "pod.failed",
        "deployment.reconciled",
        "ingress.created"
    ]) {
        app.on(event, logEvent(event));
    }

    const resources = {
        cpuRequest: 250,
        memoryRequest: 256,
        cpuLimit: 500,
        memoryLimit: 512
    };

    app.addDeployment(
        new Deployment(
            "frontend",
            "nginx:1.27",
            80,
            resources,
            2
        )
    );

    app.addDeployment(
        new Deployment(
            "api",
            "node:22-alpine",
            3000,
            resources,
            3
        )
    );

    app.addDeployment(
        new Deployment(
            "database",
            "postgres:17",
            5432,
            {
                cpuRequest: 500,
                memoryRequest: 1024,
                cpuLimit: 1000,
                memoryLimit: 2048
            },
            1
        )
    );

    app.addDeployment(
        new Deployment(
            "cache",
            "redis:7.4",
            6379,
            resources,
            1
        )
    );

    app.addService(
        new Service(
            "frontend-service",
            "frontend",
            80,
            80,
            ServiceType.CLUSTER_IP
        )
    );

    app.addService(
        new Service(
            "api-service",
            "api",
            80,
            3000,
            ServiceType.CLUSTER_IP
        )
    );

    app.addService(
        new Service(
            "database-service",
            "database",
            5432,
            5432,
            ServiceType.CLUSTER_IP
        )
    );

    app.addService(
        new Service(
            "cache-service",
            "cache",
            6379,
            6379,
            ServiceType.CLUSTER_IP
        )
    );

    app.storage.createClaim(
        "postgres-data",
        20,
        "ReadWriteOnce",
        "standard"
    );

    app.secrets.create("database-credentials", {
        username: "application_user",
        password: crypto.randomBytes(32).toString("hex")
    });

    app.addIngress(
        "app.example.com",
        "/",
        "frontend-service",
        80
    );

    app.addIngress(
        "app.example.com",
        "/api",
        "api-service",
        80
    );

    app.addAutoscaler(
        new HorizontalPodAutoscaler(
            "api-hpa",
            "api",
            2,
            10,
            70
        )
    );

    console.log("\nINGRESS ROUTING");

    console.log(
        app.ingress.resolve(
            "app.example.com",
            "/api/users"
        )
    );

    console.log("\nAUTOSCALING");

    const desired = await app.scaleFromMetrics("api-hpa", 140);
    console.log("Desired API replicas:", desired);

    console.log("\nPOD FAILURE RECOVERY");

    const api = app.deployments.get("api");
    const failedPod = api.getReadyPods()[0].id;

    app.simulateFailure("api", failedPod);

    console.log("\nSECRET INSPECTION");
    console.log(app.secrets.inspect("database-credentials"));

    console.log("\nFINAL APPLICATION STATE");
    console.log(JSON.stringify(app.getReport(), null, 2));
}

main().catch(error => {
    console.error("Application deployment failed:", error.message);
    process.exitCode = 1;
});
