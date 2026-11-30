"use strict";

/*
 * Kubernetes Services networking simulator.
 * Node.js 18+ | No external dependencies.
 *
 * Demonstrates ClusterIP, NodePort, LoadBalancer,
 * endpoint reconciliation, DNS and asynchronous routing.
 */

const net = require("node:net");
const { EventEmitter } = require("node:events");

const SERVICE_TYPES = Object.freeze({
    CLUSTER_IP: "ClusterIP",
    NODE_PORT: "NodePort",
    LOAD_BALANCER: "LoadBalancer"
});

const SERVICE_STATES = Object.freeze({
    PENDING: "Pending",
    ACTIVE: "Active",
    FAILED: "Failed"
});

class KubernetesError extends Error {}
class ValidationError extends KubernetesError {}
class NotFoundError extends KubernetesError {}
class EndpointUnavailableError extends KubernetesError {}
class PortConflictError extends KubernetesError {}

function validateName(name) {
    if (
        typeof name !== "string" ||
        !/^[a-z0-9]([-a-z0-9]*[a-z0-9])?$/.test(name)
    ) {
        throw new ValidationError(`Invalid resource name: ${name}`);
    }
}

function validatePort(port, label = "port") {
    if (
        !Number.isInteger(port) ||
        port < 1 ||
        port > 65535
    ) {
        throw new ValidationError(`Invalid ${label}: ${port}`);
    }
}

function validatePrivateIP(ip) {
    if (net.isIP(ip) !== 4) {
        throw new ValidationError(`Invalid IPv4 address: ${ip}`);
    }

    const parts = ip.split(".").map(Number);

    const privateAddress =
        parts[0] === 10 ||
        (parts[0] === 172 && parts[1] >= 16 && parts[1] <= 31) ||
        (parts[0] === 192 && parts[1] === 168);

    if (!privateAddress) {
        throw new ValidationError("Expected a private IPv4 address");
    }
}

class IPPool {
    constructor(prefix, start, end) {
        this.prefix = prefix;
        this.start = start;
        this.end = end;
        this.allocated = new Set();
    }

    allocate() {
        for (let i = this.start; i <= this.end; i++) {
            const address = `${this.prefix}${i}`;

            if (!this.allocated.has(address)) {
                this.allocated.add(address);
                return address;
            }
        }

        throw new KubernetesError("IP pool exhausted");
    }

    release(address) {
        this.allocated.delete(address);
    }
}

class Pod {
    constructor({
        name,
        namespace = "default",
        labels = {},
        ip,
        ports = {},
        ready = true
    }) {
        validateName(name);
        validateName(namespace);
        validatePrivateIP(ip);

        if (
            typeof labels !== "object" ||
            labels === null ||
            Array.isArray(labels)
        ) {
            throw new ValidationError("Labels must be an object");
        }

        for (const [name, port] of Object.entries(ports)) {
            validateName(name);
            validatePort(port);
        }

        this.name = name;
        this.namespace = namespace;
        this.labels = Object.freeze({ ...labels });
        this.ip = ip;
        this.ports = Object.freeze({ ...ports });
        this.ready = Boolean(ready);
    }

    get key() {
        return `${this.namespace}/${this.name}`;
    }
}

class Service {
    constructor({
        name,
        namespace = "default",
        selector,
        type,
        ports
    }) {
        validateName(name);
        validateName(namespace);

        if (!Object.values(SERVICE_TYPES).includes(type)) {
            throw new ValidationError("Unsupported Service type");
        }

        if (
            !selector ||
            typeof selector !== "object" ||
            Array.isArray(selector) ||
            Object.keys(selector).length === 0
        ) {
            throw new ValidationError("A non-empty selector is required");
        }

        if (!Array.isArray(ports) || ports.length === 0) {
            throw new ValidationError("At least one port is required");
        }

        const names = new Set();

        for (const port of ports) {
            validateName(port.name);
            validatePort(port.port, "service port");
            validatePort(port.targetPort, "target port");

            if (names.has(port.name)) {
                throw new ValidationError("Duplicate port name");
            }

            names.add(port.name);

            if (port.nodePort !== undefined) {
                validatePort(port.nodePort, "node port");

                if (port.nodePort < 30000 || port.nodePort > 32767) {
                    throw new ValidationError("NodePort outside valid range");
                }
            }

            if (
                type === SERVICE_TYPES.CLUSTER_IP &&
                port.nodePort !== undefined
            ) {
                throw new ValidationError(
                    "ClusterIP does not expose NodePorts"
                );
            }

            if (
                type !== SERVICE_TYPES.CLUSTER_IP &&
                port.nodePort === undefined
            ) {
                throw new ValidationError(
                    `${type} requires a NodePort in this simulator`
                );
            }
        }

        this.name = name;
        this.namespace = namespace;
        this.selector = Object.freeze({ ...selector });
        this.type = type;
        this.ports = ports.map(p => Object.freeze({ ...p }));
        this.clusterIP = null;
        this.externalIP = null;
        this.endpoints = new Set();
        this.state = SERVICE_STATES.PENDING;
    }

    get key() {
        return `${this.namespace}/${this.name}`;
    }

    get dnsName() {
        return `${this.name}.${this.namespace}.svc.cluster.local`;
    }
}

class DNSRegistry {
    constructor() {
        this.records = new Map();
    }

    register(service) {
        if (!service.clusterIP) {
            throw new KubernetesError("Cannot register without ClusterIP");
        }

        this.records.set(service.dnsName, service.clusterIP);
        this.records.set(
            `${service.name}.${service.namespace}`,
            service.clusterIP
        );
    }

    unregister(service) {
        this.records.delete(service.dnsName);
        this.records.delete(
            `${service.name}.${service.namespace}`
        );
    }

    resolve(hostname) {
        const address = this.records.get(hostname);

        if (!address) {
            throw new NotFoundError(`DNS record not found: ${hostname}`);
        }

        return address;
    }
}

class KubernetesCluster extends EventEmitter {
    constructor() {
        super();

        this.pods = new Map();
        this.services = new Map();
        this.nodePorts = new Map();
        this.roundRobinCounters = new Map();

        this.nodes = new Set([
            "192.168.1.10",
            "192.168.1.11"
        ]);

        this.clusterIPs = new IPPool("10.96.0.", 1, 254);
        this.externalIPs = new IPPool("203.0.113.", 1, 14);

        this.dns = new DNSRegistry();
    }

    addPod(pod) {
        if (this.pods.has(pod.key)) {
            throw new ValidationError(`Duplicate Pod: ${pod.key}`);
        }

        for (const existing of this.pods.values()) {
            if (existing.ip === pod.ip) {
                throw new ValidationError("Duplicate Pod IP");
            }
        }

        this.pods.set(pod.key, pod);
        this.reconcileNamespace(pod.namespace);

        this.emit("pod.added", pod);
    }

    setReadiness(name, namespace, ready) {
        const key = `${namespace}/${name}`;
        const pod = this.pods.get(key);

        if (!pod) {
            throw new NotFoundError(`Pod not found: ${key}`);
        }

        pod.ready = Boolean(ready);

        this.reconcileNamespace(namespace);

        this.emit("pod.readinessChanged", {
            key,
            ready: pod.ready
        });
    }

    removePod(name, namespace) {
        const key = `${namespace}/${name}`;

        if (!this.pods.delete(key)) {
            throw new NotFoundError(key);
        }

        this.reconcileNamespace(namespace);
        this.emit("pod.removed", key);
    }

    createService(service) {
        if (this.services.has(service.key)) {
            throw new ValidationError("Service already exists");
        }

        const reserved = [];

        try {
            for (const port of service.ports) {
                if (port.nodePort === undefined) continue;

                if (this.nodePorts.has(port.nodePort)) {
                    throw new PortConflictError(
                        `NodePort ${port.nodePort} is occupied`
                    );
                }

                this.nodePorts.set(port.nodePort, service.key);
                reserved.push(port.nodePort);
            }

            service.clusterIP = this.clusterIPs.allocate();

            if (service.type === SERVICE_TYPES.LOAD_BALANCER) {
                service.externalIP = this.externalIPs.allocate();
            }

            this.services.set(service.key, service);

            this.reconcile(service);
            this.dns.register(service);

            this.emit("service.created", service);

            return service;

        } catch (error) {
            for (const port of reserved) {
                this.nodePorts.delete(port);
            }

            if (service.clusterIP) {
                this.clusterIPs.release(service.clusterIP);
                service.clusterIP = null;
            }

            if (service.externalIP) {
                this.externalIPs.release(service.externalIP);
                service.externalIP = null;
            }

            throw error;
        }
    }

    reconcileNamespace(namespace) {
        for (const service of this.services.values()) {
            if (service.namespace === namespace) {
                this.reconcile(service);
            }
        }
    }

    reconcile(service) {
        const endpoints = new Set();

        for (const pod of this.pods.values()) {
            if (
                pod.namespace !== service.namespace ||
                !pod.ready
            ) {
                continue;
            }

            const matches = Object.entries(service.selector)
                .every(([key, value]) => pod.labels[key] === value);

            if (matches) {
                endpoints.add(pod.ip);
            }
        }

        const oldCount = service.endpoints.size;
        service.endpoints = endpoints;

        service.state = endpoints.size > 0
            ? SERVICE_STATES.ACTIVE
            : SERVICE_STATES.PENDING;

        if (oldCount !== endpoints.size) {
            this.emit("service.endpointsChanged", {
                service: service.key,
                endpointCount: endpoints.size
            });
        }
    }

    getService(name, namespace = "default") {
        const service = this.services.get(`${namespace}/${name}`);

        if (!service) {
            throw new NotFoundError(`Service not found: ${name}`);
        }

        return service;
    }

    chooseEndpoint(service) {
        const endpoints = [...service.endpoints].sort();

        if (endpoints.length === 0) {
            throw new EndpointUnavailableError(
                `No healthy endpoints for ${service.key}`
            );
        }

        const counter = this.roundRobinCounters.get(service.key) ?? 0;
        const selected = endpoints[counter % endpoints.length];

        this.roundRobinCounters.set(service.key, counter + 1);

        return this.findPodByIP(selected);
    }

    findPodByIP(ip) {
        for (const pod of this.pods.values()) {
            if (pod.ip === ip && pod.ready) return pod;
        }

        throw new EndpointUnavailableError(`Endpoint unavailable: ${ip}`);
    }

    getServicePort(service, portNumber) {
        const port = service.ports.find(p => p.port === portNumber);

        if (!port) {
            throw new ValidationError(
                `Service port ${portNumber} is not exposed`
            );
        }

        return port;
    }

    async connect(serviceName, namespace, portNumber) {
        await Promise.resolve();

        const service = this.getService(serviceName, namespace);
        const port = this.getServicePort(service, portNumber);
        const pod = this.chooseEndpoint(service);

        if (!Object.values(pod.ports).includes(port.targetPort)) {
            throw new EndpointUnavailableError(
                `Target port ${port.targetPort} is not exposed by ${pod.name}`
            );
        }

        const result = {
            service: service.dnsName,
            serviceIP: service.clusterIP,
            servicePort: port.port,
            targetPort: port.targetPort,
            pod: pod.name,
            podIP: pod.ip,
            status: "CONNECTED"
        };

        this.emit("connection.established", result);

        return result;
    }

    async connectNodePort(nodeIP, nodePort) {
        await Promise.resolve();

        if (!this.nodes.has(nodeIP)) {
            throw new ValidationError("Unknown node address");
        }

        const key = this.nodePorts.get(nodePort);

        if (!key) {
            throw new NotFoundError(`NodePort ${nodePort} not found`);
        }

        const service = this.services.get(key);
        const port = service.ports.find(
            p => p.nodePort === nodePort
        );

        const pod = this.chooseEndpoint(service);

        if (!Object.values(pod.ports).includes(port.targetPort)) {
            throw new EndpointUnavailableError("Backend target port unavailable");
        }

        return {
            nodeIP,
            nodePort,
            service: service.key,
            podIP: pod.ip,
            targetPort: port.targetPort,
            status: "CONNECTED"
        };
    }

    async connectLoadBalancer(externalIP, portNumber) {
        await Promise.resolve();

        const service = [...this.services.values()].find(
            s => s.externalIP === externalIP
        );

        if (!service || service.type !== SERVICE_TYPES.LOAD_BALANCER) {
            throw new NotFoundError("LoadBalancer address not found");
        }

        return this.connect(
            service.name,
            service.namespace,
            portNumber
        );
    }

    deleteService(name, namespace = "default") {
        const service = this.getService(name, namespace);

        this.dns.unregister(service);

        for (const port of service.ports) {
            if (port.nodePort !== undefined) {
                this.nodePorts.delete(port.nodePort);
            }
        }

        this.clusterIPs.release(service.clusterIP);

        if (service.externalIP) {
            this.externalIPs.release(service.externalIP);
        }

        this.services.delete(service.key);
        this.roundRobinCounters.delete(service.key);

        this.emit("service.deleted", service.key);
    }

    report() {
        return {
            pods: [...this.pods.values()].map(p => ({
                name: p.name,
                namespace: p.namespace,
                ip: p.ip,
                ready: p.ready
            })),
            services: [...this.services.values()].map(s => ({
                name: s.name,
                namespace: s.namespace,
                type: s.type,
                clusterIP: s.clusterIP,
                externalIP: s.externalIP,
                dns: s.dnsName,
                state: s.state,
                endpoints: [...s.endpoints]
            }))
        };
    }
}

async function main() {
    const cluster = new KubernetesCluster();

    cluster.on("service.created", service => {
        console.log(`EVENT: Service created: ${service.key}`);
    });

    cluster.on("service.endpointsChanged", event => {
        console.log(
            `EVENT: ${event.service} has ${event.endpointCount} endpoints`
        );
    });

    cluster.addPod(new Pod({
        name: "api-1",
        namespace: "production",
        labels: { app: "api", tier: "backend" },
        ip: "10.244.1.10",
        ports: { http: 8080 }
    }));

    cluster.addPod(new Pod({
        name: "api-2",
        namespace: "production",
        labels: { app: "api", tier: "backend" },
        ip: "10.244.2.10",
        ports: { http: 8080 }
    }));

    cluster.addPod(new Pod({
        name: "frontend-1",
        namespace: "production",
        labels: { app: "frontend" },
        ip: "10.244.1.20",
        ports: { http: 3000 }
    }));

    cluster.createService(new Service({
        name: "api",
        namespace: "production",
        selector: { app: "api" },
        type: SERVICE_TYPES.CLUSTER_IP,
        ports: [
            { name: "http", port: 80, targetPort: 8080 }
        ]
    }));

    cluster.createService(new Service({
        name: "frontend",
        namespace: "production",
        selector: { app: "frontend" },
        type: SERVICE_TYPES.NODE_PORT,
        ports: [
            {
                name: "http",
                port: 80,
                targetPort: 3000,
                nodePort: 30080
            }
        ]
    }));

    cluster.createService(new Service({
        name: "public-api",
        namespace: "production",
        selector: { app: "api" },
        type: SERVICE_TYPES.LOAD_BALANCER,
        ports: [
            {
                name: "https",
                port: 443,
                targetPort: 8080,
                nodePort: 30443
            }
        ]
    }));

    console.log("\nDNS DISCOVERY");

    console.log(
        cluster.dns.resolve(
            "api.production.svc.cluster.local"
        )
    );

    console.log("\nCLUSTERIP");

    console.log(await cluster.connect("api", "production", 80));

    console.log("\nNODEPORT");

    console.log(
        await cluster.connectNodePort("192.168.1.10", 30080)
    );

    console.log("\nLOADBALANCER");

    const publicService = cluster.getService(
        "public-api",
        "production"
    );

    console.log(
        await cluster.connectLoadBalancer(
            publicService.externalIP,
            443
        )
    );

    console.log("\nREADINESS CHANGE");

    cluster.setReadiness("api-1", "production", false);

    console.log(cluster.getService("api", "production").endpoints);

    console.log("\nVALIDATION");

    try {
        cluster.createService(new Service({
            name: "invalid",
            namespace: "production",
            selector: { app: "api" },
            type: SERVICE_TYPES.NODE_PORT,
            ports: [
                { name: "http", port: 80, targetPort: 8080 }
            ]
        }));
    } catch (error) {
        console.log(`Expected validation error: ${error.message}`);
    }

    console.log("\nFINAL INVENTORY");

    console.log(JSON.stringify(cluster.report(), null, 2));

    console.log("\nALL OPERATIONS COMPLETED");
}

main().catch(error => {
    console.error("CLUSTER SIMULATION FAILED:", error);
    process.exitCode = 1;
});
