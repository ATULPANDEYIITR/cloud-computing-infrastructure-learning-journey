"use strict";

/**
 * Infrastructure Testing and Policy-as-Code Validator.
 * Compatible with Node.js 18+.
 */

const fs = require("node:fs");

const ALLOWED_TYPES = new Set([
    "compute",
    "database",
    "storage",
    "network"
]);

const ALLOWED_ENVIRONMENTS = new Set([
    "development",
    "staging",
    "production"
]);

const REQUIRED_TAGS = ["owner", "environment"];
const FORBIDDEN_PORTS = new Set([22, 3389]);
const ALLOWED_PUBLIC_PORTS = new Set([80, 443]);

const MAX_RESOURCES = 10000;
const MAX_FILE_SIZE = 10 * 1024 * 1024;

class InfrastructureValidator {
    constructor() {
        this.findings = [];
    }

    addFinding(resourceId, code, severity, message) {
        this.findings.push({
            resource_id: resourceId,
            code,
            severity,
            message
        });
    }

    validateResource(resource, index) {
        if (
            resource === null ||
            typeof resource !== "object" ||
            Array.isArray(resource)
        ) {
            this.addFinding(
                `index-${index}`,
                "INVALID_RESOURCE",
                "ERROR",
                "Resource must be a JSON object."
            );
            return;
        }

        let resourceId = resource.id;

        if (
            typeof resourceId !== "string" ||
            resourceId.trim().length === 0
        ) {
            resourceId = `index-${index}`;

            this.addFinding(
                resourceId,
                "INVALID_ID",
                "ERROR",
                "Resource ID must be a non-empty string."
            );
        }

        const resourceType = resource.type;

        if (!ALLOWED_TYPES.has(resourceType)) {
            this.addFinding(
                resourceId,
                "INVALID_RESOURCE_TYPE",
                "ERROR",
                "Unsupported infrastructure resource type."
            );
            return;
        }

        let tags = resource.tags;

        if (
            tags === null ||
            typeof tags !== "object" ||
            Array.isArray(tags)
        ) {
            this.addFinding(
                resourceId,
                "INVALID_TAGS",
                "ERROR",
                "Tags must be a JSON object."
            );
            tags = {};
        }

        for (const tag of REQUIRED_TAGS) {
            if (
                typeof tags[tag] !== "string" ||
                tags[tag].trim().length === 0
            ) {
                this.addFinding(
                    resourceId,
                    "MISSING_REQUIRED_TAG",
                    "ERROR",
                    `Required tag '${tag}' is missing or empty.`
                );
            }
        }

        const environment = tags.environment;

        if (
            typeof environment === "string" &&
            environment.trim().length > 0 &&
            !ALLOWED_ENVIRONMENTS.has(environment)
        ) {
            this.addFinding(
                resourceId,
                "INVALID_ENVIRONMENT",
                "ERROR",
                "Environment must be development, staging, or production."
            );
        }

        const publicAccess = resource.public_access;

        if (typeof publicAccess !== "boolean") {
            this.addFinding(
                resourceId,
                "INVALID_PUBLIC_ACCESS",
                "ERROR",
                "public_access must be a boolean."
            );
        } else {
            if (
                publicAccess &&
                ["database", "storage"].includes(resourceType)
            ) {
                this.addFinding(
                    resourceId,
                    "PUBLIC_RESOURCE_EXPOSURE",
                    "ERROR",
                    "Database and storage resources must not be publicly accessible."
                );
            }

            if (
                publicAccess &&
                environment === "production"
            ) {
                this.addFinding(
                    resourceId,
                    "PUBLIC_PRODUCTION_RESOURCE",
                    "ERROR",
                    "Production resources must not be publicly accessible."
                );
            }
        }

        const encryption = resource.encryption_enabled;

        if (typeof encryption !== "boolean") {
            this.addFinding(
                resourceId,
                "INVALID_ENCRYPTION_SETTING",
                "ERROR",
                "encryption_enabled must be a boolean."
            );
        } else if (
            ["database", "storage"].includes(resourceType) &&
            !encryption
        ) {
            this.addFinding(
                resourceId,
                "ENCRYPTION_REQUIRED",
                "ERROR",
                "Database and storage resources require encryption."
            );
        }

        let ports = resource.open_ports;

        if (!Array.isArray(ports)) {
            this.addFinding(
                resourceId,
                "INVALID_PORT_LIST",
                "ERROR",
                "open_ports must be an array."
            );
            ports = [];
        }

        const seenPorts = new Set();

        for (const port of ports) {
            if (
                !Number.isInteger(port) ||
                port < 1 ||
                port > 65535
            ) {
                this.addFinding(
                    resourceId,
                    "INVALID_PORT",
                    "ERROR",
                    `Invalid network port: ${String(port)}.`
                );
                continue;
            }

            if (seenPorts.has(port)) {
                this.addFinding(
                    resourceId,
                    "DUPLICATE_PORT",
                    "WARNING",
                    `Port ${port} appears more than once.`
                );
                continue;
            }

            seenPorts.add(port);

            if (FORBIDDEN_PORTS.has(port)) {
                this.addFinding(
                    resourceId,
                    "ADMIN_PORT_EXPOSED",
                    "ERROR",
                    `Administrative port ${port} must not be exposed.`
                );
            } else if (!ALLOWED_PUBLIC_PORTS.has(port)) {
                this.addFinding(
                    resourceId,
                    "UNAPPROVED_PORT",
                    "WARNING",
                    `Port ${port} requires explicit security approval.`
                );
            }
        }
    }

    validate(document) {
        this.findings = [];

        if (
            document === null ||
            typeof document !== "object" ||
            Array.isArray(document)
        ) {
            throw new Error("Input must be a JSON object.");
        }

        if (!Array.isArray(document.resources)) {
            throw new Error("'resources' must be an array.");
        }

        if (document.resources.length > MAX_RESOURCES) {
            throw new Error(
                `Maximum supported resources: ${MAX_RESOURCES}.`
            );
        }

        const seenIds = new Set();

        document.resources.forEach((resource, index) => {
            if (
                resource !== null &&
                typeof resource === "object" &&
                !Array.isArray(resource) &&
                typeof resource.id === "string" &&
                resource.id.trim().length > 0
            ) {
                if (seenIds.has(resource.id)) {
                    this.addFinding(
                        resource.id,
                        "DUPLICATE_RESOURCE_ID",
                        "ERROR",
                        "Resource IDs must be unique."
                    );
                } else {
                    seenIds.add(resource.id);
                }
            }

            this.validateResource(resource, index);
        });

        const errors = this.findings.filter(
            finding => finding.severity === "ERROR"
        ).length;

        const warnings = this.findings.filter(
            finding => finding.severity === "WARNING"
        ).length;

        return {
            status: errors > 0 ? "FAILED" : "PASSED",
            total_resources: document.resources.length,
            total_findings: this.findings.length,
            errors,
            warnings,
            findings: this.findings
        };
    }
}

function main() {
    const inputPath = process.argv[2];

    if (!inputPath || process.argv.length !== 3) {
        console.error(
            "Usage: node infrastructure_validator.js <input.json>"
        );
        process.exit(2);
    }

    try {
        if (!fs.existsSync(inputPath)) {
            throw new Error("Input file does not exist.");
        }

        const stats = fs.statSync(inputPath);

        if (!stats.isFile()) {
            throw new Error("Input path must identify a file.");
        }

        if (stats.size > MAX_FILE_SIZE) {
            throw new Error("Input file exceeds the 10 MB limit.");
        }

        const document = JSON.parse(
            fs.readFileSync(inputPath, "utf8")
        );

        const validator = new InfrastructureValidator();
        const result = validator.validate(document);

        process.stdout.write(
            JSON.stringify(result, null, 2) + "\n"
        );

        process.exitCode = result.status === "FAILED" ? 1 : 0;

    } catch (error) {
        console.error(JSON.stringify({
            status: "INPUT_ERROR",
            message: error.message
        }));

        process.exitCode = 2;
    }
}

if (require.main === module) {
    main();
}

module.exports = { InfrastructureValidator };
