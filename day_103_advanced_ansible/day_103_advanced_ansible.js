"use strict";

/**
 * Reusable Automation Engine.
 * Features: RBAC, reusable templates, handler registry, environment vault,
 * execution validation, and audit logging.
 */

const crypto = require("node:crypto");

class AutomationError extends Error {}
class AuthorizationError extends AutomationError {}
class ValidationError extends AutomationError {}
class VaultError extends AutomationError {}

const IDENTIFIER_PATTERN = /^[a-zA-Z0-9_-]{1,64}$/;
const PLACEHOLDER_PATTERN = /\{\{([a-zA-Z_][a-zA-Z0-9_]*)\}\}/g;

class SecretVault {
    get(secretName) {
        if (!IDENTIFIER_PATTERN.test(secretName)) {
            throw new ValidationError("Invalid secret reference.");
        }

        const value = process.env[secretName];

        if (!value) {
            throw new VaultError(
                `Required secret '${secretName}' is unavailable.`
            );
        }

        if (value.length > 4096) {
            throw new VaultError("Secret exceeds permitted size.");
        }

        return value;
    }
}

class HandlerRegistry {
    constructor() {
        this.handlers = new Map();
    }

    register(name, handler) {
        if (!IDENTIFIER_PATTERN.test(name)) {
            throw new ValidationError("Invalid handler name.");
        }

        if (typeof handler !== "function") {
            throw new ValidationError("Handler must be a function.");
        }

        if (this.handlers.has(name)) {
            throw new ValidationError(`Handler '${name}' already exists.`);
        }

        this.handlers.set(name, handler);
    }

    execute(name, context) {
        const handler = this.handlers.get(name);

        if (!handler) {
            throw new ValidationError(`Unknown handler '${name}'.`);
        }

        return handler(context);
    }
}

class AutomationEngine {
    constructor() {
        this.roles = new Map([
            ["admin", new Set(["run:notify", "run:report", "manage:*"])],
            ["operator", new Set(["run:notify"])],
            ["analyst", new Set(["run:report"])]
        ]);

        this.templates = new Map([
            ["welcome", {
                name: "welcome",
                handler: "notify",
                permission: "run:notify",
                message:
                    "Welcome, {{name}}. Your automation request was processed.",
                secretName: "AUTOMATION_SECRET_NOTIFY",
                enabled: true
            }],
            ["daily-report", {
                name: "daily-report",
                handler: "report",
                permission: "run:report",
                message: "Daily automation report for {{name}}.",
                secretName: null,
                enabled: true
            }]
        ]);

        this.vault = new SecretVault();
        this.registry = new HandlerRegistry();
        this.auditLog = [];

        this.registry.register("notify", this.notifyHandler.bind(this));
        this.registry.register("report", this.reportHandler.bind(this));
    }

    validateIdentifier(value) {
        if (
            typeof value !== "string" ||
            !IDENTIFIER_PATTERN.test(value)
        ) {
            throw new ValidationError("Invalid identifier.");
        }
    }

    hasPermission(roleName, permission) {
        const permissions = this.roles.get(roleName);

        return Boolean(
            permissions &&
            (permissions.has(permission) || permissions.has("manage:*"))
        );
    }

    registerTemplate(template, roleName) {
        this.validateIdentifier(template.name);
        this.validateIdentifier(template.handler);

        if (!this.hasPermission(roleName, "manage:*")) {
            throw new AuthorizationError(
                "Template management permission denied."
            );
        }

        if (this.templates.has(template.name)) {
            throw new ValidationError("Template already exists.");
        }

        if (!this.registry.handlers.has(template.handler)) {
            throw new ValidationError("Unknown handler.");
        }

        if (
            typeof template.message !== "string" ||
            template.message.length > 2000
        ) {
            throw new ValidationError("Invalid template message.");
        }

        if (template.secretName) {
            this.validateIdentifier(template.secretName);
        }

        this.templates.set(template.name, {
            ...template,
            enabled: template.enabled !== false
        });
    }

    renderTemplate(message, values) {
        const placeholders = [
            ...message.matchAll(PLACEHOLDER_PATTERN)
        ].map(match => match[1]);

        for (const key of placeholders) {
            if (!Object.hasOwn(values, key)) {
                throw new ValidationError(
                    `Missing template variable: ${key}`
                );
            }
        }

        for (const value of Object.values(values)) {
            if (
                typeof value !== "string" ||
                value.length > 500 ||
                /[\x00-\x08\x0B\x0C\x0E-\x1F]/.test(value)
            ) {
                throw new ValidationError("Invalid template value.");
            }
        }

        return message.replace(
            PLACEHOLDER_PATTERN,
            (_, key) => values[key]
        );
    }

    notifyHandler({ message, secret }) {
        if (!secret) {
            throw new VaultError("Notification authentication unavailable.");
        }

        // Simulated delivery. Credentials are never returned or logged.
        return {
            handler: "notify",
            delivery: "simulated",
            message,
            authenticated: true
        };
    }

    reportHandler({ message }) {
        return {
            handler: "report",
            status: "generated",
            message,
            generatedAt: new Date().toISOString()
        };
    }

    execute(templateName, roleName, name) {
        const executionId = crypto.randomUUID();
        const timestamp = new Date().toISOString();

        try {
            this.validateIdentifier(templateName);
            this.validateIdentifier(roleName);

            if (
                typeof name !== "string" ||
                !name.trim() ||
                name.length > 500 ||
                /[\x00-\x08\x0B\x0C\x0E-\x1F]/.test(name)
            ) {
                throw new ValidationError("Invalid name.");
            }

            const template = this.templates.get(templateName);

            if (!template || !template.enabled) {
                throw new ValidationError("Template unavailable.");
            }

            if (!this.hasPermission(roleName, template.permission)) {
                throw new AuthorizationError(
                    "Role lacks execution permission."
                );
            }

            const message = this.renderTemplate(
                template.message,
                { name: name.trim() }
            );

            const context = { message };

            if (template.secretName) {
                context.secret = this.vault.get(template.secretName);
            }

            const output = this.registry.execute(
                template.handler,
                context
            );

            const result = {
                executionId,
                template: templateName,
                handler: template.handler,
                status: "success",
                output,
                timestamp
            };

            this.audit(result, roleName);
            return result;

        } catch (error) {
            const result = {
                executionId,
                template: templateName,
                status: "failed",
                error: error instanceof AutomationError
                    ? error.message
                    : "Unexpected execution failure.",
                timestamp
            };

            this.audit(result, roleName);

            if (error instanceof AutomationError) {
                throw error;
            }

            throw new AutomationError("Unexpected execution failure.");
        }
    }

    audit(result, roleName) {
        this.auditLog.push({
            executionId: result.executionId,
            template: result.template,
            role: roleName,
            status: result.status,
            timestamp: result.timestamp
        });
    }

    listTemplates() {
        return [...this.templates.values()].map(template => ({
            name: template.name,
            handler: template.handler,
            permission: template.permission,
            enabled: template.enabled
        }));
    }
}

function main() {
    const args = process.argv.slice(2);
    const engine = new AutomationEngine();

    try {
        if (args.length === 1 && args[0] === "list") {
            console.log(JSON.stringify(engine.listTemplates(), null, 2));
            return 0;
        }

        if (
            args.length !== 4 ||
            args[0] !== "run"
        ) {
            console.error(
                "Usage:\n" +
                "  node automation.js list\n" +
                "  node automation.js run <template> <role> <name>"
            );
            return 2;
        }

        const [, template, role, name] = args;
        const result = engine.execute(template, role, name);

        console.log(JSON.stringify(result, null, 2));
        return 0;

    } catch (error) {
        console.error(`ERROR: ${error.message}`);
        return 1;
    }
}

if (require.main === module) {
    process.exitCode = main();
}

module.exports = {
    AutomationEngine,
    SecretVault,
    HandlerRegistry,
    AutomationError
};
