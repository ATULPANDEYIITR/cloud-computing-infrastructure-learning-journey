"use strict";

/*
 * Kubernetes Networking Event and Policy Engine
 *
 * Implements:
 * - CNI address management
 * - Pod lifecycle events
 * - Namespace and label-based selection
 * - Service endpoint reconciliation
 * - NetworkPolicy evaluation
 * - Ingress host/path routing
 * - Asynchronous health checks
 * - Network diagnostics
 *
 * Runtime: Node.js 18+
 * Dependencies: None
 */

const { EventEmitter } = require("node:events");
const net = require("node:net");
const assert = require("node:assert/strict");

// ============================================================
// ERRORS
// ============================================================

class NetworkError extends Error {}
class ValidationError extends NetworkError {}
class ResourceNotFoundError extends NetworkError {}
class IPPoolExhaustedError extends NetworkError {}

// ============================================================
// VALIDATION
// ============================================================

function validateName(value, field) {
    if (
        typeof value !== "string" ||
        value.length === 0 ||
        value.length > 63 ||
        !/^[a-z0-9]([-a-z0-9]*[a-z0-9])?$/.test(value)
    ) {
        throw new ValidationError(`Invalid ${field}: ${value}`);
    }
}

function validatePort(port) {
    if (!Number.isInteger(port) || port < 1 || port > 65535) {
        throw new ValidationError(`Invalid port: ${port}`);
    }
}

function validateLabels(labels) {
    if (
        labels === null ||
        typeof labels !== "object" ||
        Array.isArray(labels)
    ) {
        throw new ValidationError("Labels must be an object.");
    }

    for (const [key, value] of Object.entries(labels)) {
        if (!key || typeof value !== "string") {
            throw new ValidationError("Invalid label entry.");
        }
    }
}

function matchesSelector(labels, selector) {
    return Object.entries(selector).every(
        ([key, value]) => labels[key] === value
    );
}

// ============================================================
// IPV4 ADDRESS MANAGEMENT
// ============================================================

function ipv4ToInteger(ip) {
    if (net.isIP(ip) !== 4) {
        throw new ValidationError(`Invalid IPv4 address: ${ip}`);
    }

    return ip.split(".").reduce(
        (result, part) => ((result << 8) | Number(part)) >>> 0,
        0
    );
}

function integerToIPv4(value) {
    return [
        (value >>> 24) & 255,
        (value >>> 16) & 255,
        (value >>> 8) & 255,
        value & 255
    ].join(".");
}

class CNIAddressPool {
    constructor(cidr) {
        const parts = cidr.split("/");
        const address = parts[0];
        const prefix = Number(parts[1]);

        if (net.isIP(address) !== 4 || !Number.isInteger(prefix) ||
            prefix < 0 || prefix > 30) {
            throw new ValidationError("Invalid Pod CIDR.");
        }

        const base = ipv4ToInteger(address);
        const mask = (0xFFFFFFFF << (32 - prefix)) >>> 0;

        this.network = (base & mask) >>> 0;
        this.broadcast = (this.network | (~mask >>> 0)) >>> 0;
        this.next = this.network + 1;

        this.allocated = new Set();
        this.capacity = this.broadcast - this.network - 1;
    }

    allocate() {
        if (this.allocated.size >= this.capacity) {
            throw new IPPoolExhaustedError(
                "Pod IP address pool exhausted."
            );
        }

        while (this.next < this.broadcast) {
            const candidate = this.next++;

            if (!this.allocated.has(candidate)) {
                this.allocated.add(candidate);
                return integerToIPv4(candidate);
            }
        }

        throw new IPPoolExhaustedError("No free Pod IP.");
    }

    release(ip) {
        const value = ipv4ToInteger(ip);

        if (!this.allocated.delete(value)) {
            throw new ResourceNotFoundError(
                `IP address is not allocated: ${ip}`
            );
        }
    }

    contains(ip) {
        const value = ipv4ToInteger(ip);

        return value > this.network && value < this.broadcast;
    }
}

// ============================================================
// POD RESOURCE
// ============================================================

class Pod {
    constructor({
        name,
        namespace,
        labels = {},
        node,
        ports = {}
    }) {
        validateName(name, "pod name");
        validateName(namespace, "namespace");
        validateName(node, "node");
        validateLabels(labels);

        this.name = name;
        this.namespace = namespace;
        this.labels = Object.freeze({ ...labels });
        this.node = node;
        this.ports = new Map();

        for (const [port, protocol] of Object.entries(ports)) {
            const numericPort = Number(port);
            validatePort(numericPort);

            if (!["TCP", "UDP"].includes(protocol)) {
                throw new ValidationError("Unsupported protocol.");
            }

            this.ports.set(numericPort, protocol);
        }

        this.ip = null;
        this.status = "Pending";
    }

    get id() {
        return `${this.namespace}/${this.name}`;
    }
}

// ============================================================
// SERVICE RESOURCE
// ============================================================

class ClusterService {
    constructor({
        name,
        namespace,
        selector,
        port,
        targetPort,
        protocol = "TCP"
    }) {
        validateName(name, "service name");
        validateName(namespace, "namespace");
        validateLabels(selector);
        validatePort(port);
        validatePort(targetPort);

        if (!["TCP", "UDP"].includes(protocol)) {
            throw new ValidationError("Invalid service protocol.");
        }

        this.name = name;
        this.namespace = namespace;
        this.selector = Object.freeze({ ...selector });
        this.port = port;
        this.targetPort = targetPort;
        this.protocol = protocol;

        this.clusterIP = null;
        this.endpoints = new Map();
    }

    get dnsName() {
        return `${this.name}.${this.namespace}.svc.cluster.local`;
    }
}

// ============================================================
// NETWORK POLICY
// ============================================================

class NetworkPolicy {
    constructor({
        name,
        namespace,
        selector,
        policyTypes,
        ingress = [],
        egress = []
    }) {
        validateName(name, "policy name");
        validateName(namespace, "namespace");
        validateLabels(selector);

        const validTypes = ["Ingress", "Egress"];

        if (
            !Array.isArray(policyTypes) ||
            policyTypes.length === 0 ||
            policyTypes.some(type => !validTypes.includes(type))
        ) {
            throw new ValidationError("Invalid policy types.");
        }

        this.name = name;
        this.namespace = namespace;
        this.selector = Object.freeze({ ...selector });
        this.policyTypes = new Set(policyTypes);

        this.ingress = ingress.map(rule => this.validateRule(rule));
        this.egress = egress.map(rule => this.validateRule(rule));
    }

    validateRule(rule) {
        const ports = rule.ports ?? [];

        for (const port of ports) {
            validatePort(port);
        }

        return Object.freeze({
            namespace: rule.namespace ?? null,
            labels: Object.freeze({ ...(rule.labels ?? {}) }),
            ports: new Set(ports),
            protocol: rule.protocol ?? "TCP"
        });
    }

    selects(pod) {
        return (
            pod.namespace === this.namespace &&
            matchesSelector(pod.labels, this.selector)
        );
    }

    matchesPeer(rule, peer) {
        return (
            (!rule.namespace || peer.namespace === rule.namespace) &&
            matchesSelector(peer.labels, rule.labels)
        );
    }
}

// ============================================================
// INGRESS
// ============================================================

class IngressController {

    constructor(cluster) {
        this.cluster = cluster;
        this.routes = [];
    }

    addRoute({
        host,
        path,
        serviceName,
        namespace,
        servicePort
    }) {
        if (
            typeof host !== "string" ||
            !host ||
            typeof path !== "string" ||
            !path.startsWith("/")
        ) {
            throw new ValidationError("Invalid ingress route.");
        }

        validatePort(servicePort);
        validateName(serviceName, "service name");
        validateName(namespace, "namespace");

        this.routes.push({
            host,
            path,
            serviceName,
            namespace,
            servicePort
        });
    }

    async route(host, path, sourcePod) {
        const candidates = this.routes
            .filter(route =>
                route.host === host &&
                path.startsWith(route.path)
            )
            .sort((a, b) => b.path.length - a.path.length);

        const selected = candidates[0];

        if (!selected) {
            throw new ResourceNotFoundError(
                "No ingress route matches the request."
            );
        }

        const service = this.cluster.getService(
            selected.namespace,
            selected.serviceName
        );

        if (service.port !== selected.servicePort) {
            throw new ValidationError(
                "Ingress backend port mismatch."
            );
        }

        return this.cluster.accessService(
            selected.namespace,
            selected.serviceName,
            sourcePod
        );
    }
}

// ============================================================
// CLUSTER NETWORK ENGINE
// ============================================================

class KubernetesNetwork extends EventEmitter {

    constructor(podCIDR) {
        super();

        this.cni = new CNIAddressPool(podCIDR);

        this.pods = new Map();
        this.services = new Map();
        this.policies = new Map();

        this.sequence = 0;

        this.ingress = new IngressController(this);
    }

    emitEvent(type, payload) {
        const event = Object.freeze({
            sequence: ++this.sequence,
            timestamp: new Date().toISOString(),
            type,
            payload
        });

        this.emit("network-event", event);
        return event;
    }

    createPod(pod) {
        if (!(pod instanceof Pod)) {
            throw new ValidationError("Expected Pod instance.");
        }

        if (this.pods.has(pod.id)) {
            throw new ValidationError("Duplicate Pod.");
        }

        pod.ip = this.cni.allocate();
        pod.status = "Running";

        this.pods.set(pod.id, pod);

        this.emitEvent("POD_CREATED", {
            pod: pod.id,
            ip: pod.ip
        });

        return pod;
    }

    deletePod(id) {
        const pod = this.pods.get(id);

        if (!pod) {
            throw new ResourceNotFoundError("Pod not found.");
        }

        this.cni.release(pod.ip);
        pod.status = "Terminated";

        this.pods.delete(id);

        // Endpoint reconciliation prevents stale service targets.
        this.reconcileServices();

        this.emitEvent("POD_DELETED", { pod: id });
    }

    createService(service) {
        const key = `${service.namespace}/${service.name}`;

        if (this.services.has(key)) {
            throw new ValidationError("Duplicate Service.");
        }

        this.services.set(key, service);
        this.reconcileService(service);

        this.emitEvent("SERVICE_CREATED", {
            service: key,
            dns: service.dnsName
        });

        return service;
    }

    getService(namespace, name) {
        const service = this.services.get(`${namespace}/${name}`);

        if (!service) {
            throw new ResourceNotFoundError("Service not found.");
        }

        return service;
    }

    addPolicy(policy) {
        if (!(policy instanceof NetworkPolicy)) {
            throw new ValidationError("Expected NetworkPolicy.");
        }

        const key = `${policy.namespace}/${policy.name}`;

        if (this.policies.has(key)) {
            throw new ValidationError("Duplicate NetworkPolicy.");
        }

        this.policies.set(key, policy);

        this.emitEvent("POLICY_CREATED", { policy: key });
    }

    reconcileService(service) {
        const endpoints = new Map();

        for (const pod of this.pods.values()) {
            if (
                pod.namespace !== service.namespace ||
                pod.status !== "Running" ||
                !matchesSelector(pod.labels, service.selector)
            ) {
                continue;
            }

            if (pod.ports.get(service.targetPort) !== service.protocol) {
                continue;
            }

            endpoints.set(pod.id, pod.ip);
        }

        service.endpoints = endpoints;
    }

    reconcileServices() {
        for (const service of this.services.values()) {
            this.reconcileService(service);
        }
    }

    // NetworkPolicy rules are additive. An isolated direction
    // requires at least one matching allow rule across policies.
    evaluateDirection(source, destination, port, protocol, direction) {
        const target = direction === "Ingress"
            ? destination
            : source;

        const peer = direction === "Ingress"
            ? source
            : destination;

        const relevant = [...this.policies.values()].filter(
            policy =>
                policy.policyTypes.has(direction) &&
                policy.selects(target)
        );

        if (relevant.length === 0) {
            return true;
        }

        for (const policy of relevant) {
            const rules = direction === "Ingress"
                ? policy.ingress
                : policy.egress;

            for (const rule of rules) {
                if (
                    rule.protocol === protocol &&
                    (!rule.ports.size || rule.ports.has(port)) &&
                    policy.matchesPeer(rule, peer)
                ) {
                    return true;
                }
            }
        }

        return false;
    }

    canConnect(source, destination, port, protocol = "TCP") {
        validatePort(port);

        if (!["TCP", "UDP"].includes(protocol)) {
            throw new ValidationError("Unsupported protocol.");
        }

        if (
            !source ||
            !destination ||
            source.status !== "Running" ||
            destination.status !== "Running"
        ) {
            return false;
        }

        if (!this.cni.contains(source.ip) ||
            !this.cni.contains(destination.ip)) {
            return false;
        }

        const destinationProtocol = destination.ports.get(port);

        if (destinationProtocol !== protocol) {
            return false;
        }

        if (source.id === destination.id) {
            return true;
        }

        return (
            this.evaluateDirection(
                source,
                destination,
                port,
                protocol,
                "Egress"
            ) &&
            this.evaluateDirection(
                source,
                destination,
                port,
                protocol,
                "Ingress"
            )
        );
    }

    async accessService(namespace, name, sourcePod) {
        const service = this.getService(namespace, name);

        this.reconcileService(service);

        const endpoints = [...service.endpoints.keys()]
            .map(id => this.pods.get(id))
            .filter(Boolean);

        for (const endpoint of endpoints) {
            // Simulates asynchronous endpoint connection handling.
            await Promise.resolve();

            if (
                this.canConnect(
                    sourcePod,
                    endpoint,
                    service.targetPort,
                    service.protocol
                )
            ) {
                this.emitEvent("SERVICE_CONNECTED", {
                    service: service.name,
                    endpoint: endpoint.id
                });

                return endpoint;
            }
        }

        this.emitEvent("SERVICE_UNAVAILABLE", {
            service: service.name
        });

        return null;
    }

    async healthCheck(pod) {
        await new Promise(resolve => setImmediate(resolve));

        return {
            pod: pod.id,
            healthy:
                pod.status === "Running" &&
                Boolean(pod.ip) &&
                this.cni.contains(pod.ip),
            address: pod.ip
        };
    }

    diagnostics() {
        this.reconcileServices();

        return {
            pods: this.pods.size,
            services: this.services.size,
            policies: this.policies.size,
            allocatedIPs: this.cni.allocated.size,
            servicesWithoutEndpoints: [
                ...this.services.values()
            ]
                .filter(service => service.endpoints.size === 0)
                .map(service => service.name)
        };
    }
}

// ============================================================
// EXECUTION
// ============================================================

async function main() {
    const cluster = new KubernetesNetwork("10.244.0.0/24");

    cluster.on("network-event", event => {
        console.log(
            `[${event.sequence}] ${event.type}`,
            event.payload
        );
    });

    const frontend = cluster.createPod(new Pod({
        name: "frontend",
        namespace: "production",
        labels: { app: "frontend" },
        node: "worker-01",
        ports: { 3000: "TCP" }
    }));

    const backend = cluster.createPod(new Pod({
        name: "backend",
        namespace: "production",
        labels: { app: "backend" },
        node: "worker-02",
        ports: { 8080: "TCP" }
    }));

    const database = cluster.createPod(new Pod({
        name: "database",
        namespace: "production",
        labels: { app: "database" },
        node: "worker-03",
        ports: { 5432: "TCP" }
    }));

    cluster.createService(new ClusterService({
        name: "backend-service",
        namespace: "production",
        selector: { app: "backend" },
        port: 80,
        targetPort: 8080
    }));

    cluster.addPolicy(new NetworkPolicy({
        name: "backend-ingress",
        namespace: "production",
        selector: { app: "backend" },
        policyTypes: ["Ingress"],
        ingress: [{
            namespace: "production",
            labels: { app: "frontend" },
            ports: [8080],
            protocol: "TCP"
        }]
    }));

    cluster.addPolicy(new NetworkPolicy({
        name: "database-ingress",
        namespace: "production",
        selector: { app: "database" },
        policyTypes: ["Ingress"],
        ingress: [{
            namespace: "production",
            labels: { app: "backend" },
            ports: [5432],
            protocol: "TCP"
        }]
    }));

    cluster.ingress.addRoute({
        host: "application.example.com",
        path: "/api",
        serviceName: "backend-service",
        namespace: "production",
        servicePort: 80
    });

    console.log("\nDirect connectivity:");

    assert.equal(cluster.canConnect(
        frontend, backend, 8080
    ), true);

    assert.equal(cluster.canConnect(
        frontend, database, 5432
    ), false);

    assert.equal(cluster.canConnect(
        backend, database, 5432
    ), true);

    console.log("Frontend -> Backend: ALLOWED");
    console.log("Frontend -> Database: DENIED");
    console.log("Backend -> Database: ALLOWED");

    console.log("\nService communication:");

    const selected = await cluster.accessService(
        "production",
        "backend-service",
        frontend
    );

    assert.ok(selected);
    console.log("Service endpoint:", selected.id);

    console.log("\nIngress routing:");

    const ingressTarget = await cluster.ingress.route(
        "application.example.com",
        "/api/users",
        frontend
    );

    assert.ok(ingressTarget);
    console.log("Ingress destination:", ingressTarget.id);

    console.log("\nHealth check:");

    console.log(await cluster.healthCheck(backend));

    console.log("\nDiagnostics:");

    console.log(JSON.stringify(cluster.diagnostics(), null, 2));

    console.log("\nEndpoint reconciliation:");

    cluster.deletePod(backend.id);

    assert.equal(
        cluster.getService("production", "backend-service")
            .endpoints.size,
        0
    );

    console.log("Deleted backend removed from Service endpoints.");

    console.log("\nAll networking tests passed.");
}

main().catch(error => {
    console.error("Networking failure:", error.message);
    process.exitCode = 1;
});
