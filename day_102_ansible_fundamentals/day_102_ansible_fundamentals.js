#!/usr/bin/env node
"use strict";

/*
 * Ansible Fundamentals: Event-driven inventory and playbook evaluator.
 *
 * Demonstrates:
 * - Inventory groups and host membership
 * - Host, group, play, and extra variables
 * - Task and module validation
 * - Asynchronous task execution
 * - Idempotent state changes
 * - Handlers and notifications
 * - Check mode
 * - Failure handling and execution reports
 *
 * Runtime: Node.js 18+
 * Dependencies: None
 *
 * Run:
 *   node ansible_fundamentals.js
 *   node ansible_fundamentals.js --check
 */

const fs = require("node:fs/promises");
const path = require("node:path");
const EventEmitter = require("node:events");

class ConfigurationError extends Error {}
class TaskExecutionError extends Error {}

const TaskStatus = Object.freeze({
    PENDING: "pending",
    CHANGED: "changed",
    OK: "ok",
    FAILED: "failed",
    SKIPPED: "skipped"
});

const MODULES = new Set([
    "package",
    "service",
    "file",
    "copy",
    "debug"
]);

class Inventory {
    constructor(groups) {
        this.groups = new Map();
        this.hosts = new Map();

        for (const [groupName, hosts] of Object.entries(groups)) {
            if (!groupName.trim() || !Array.isArray(hosts)) {
                throw new ConfigurationError(
                    `Invalid inventory group: ${groupName}`
                );
            }

            if (hosts.length === 0) {
                throw new ConfigurationError(
                    `Empty inventory group: ${groupName}`
                );
            }

            const members = [];

            for (const host of hosts) {
                this.validateHost(host);

                if (this.hosts.has(host.name)) {
                    throw new ConfigurationError(
                        `Duplicate host: ${host.name}`
                    );
                }

                const immutableHost = Object.freeze({
                    ...host,
                    variables: Object.freeze({
                        ...(host.variables || {})
                    })
                });

                this.hosts.set(host.name, immutableHost);
                members.push(immutableHost);
            }

            this.groups.set(groupName, members);
        }
    }

    validateHost(host) {
        if (
            !host ||
            typeof host.name !== "string" ||
            !host.name.trim() ||
            typeof host.address !== "string" ||
            !host.address.trim()
        ) {
            throw new ConfigurationError("Invalid host definition");
        }

        if (
            !Number.isInteger(host.port) ||
            host.port < 1 ||
            host.port > 65535
        ) {
            throw new ConfigurationError(
                `Invalid SSH port for ${host.name}`
            );
        }
    }

    select(groupName, limit) {
        const group = this.groups.get(groupName);

        if (!group) {
            throw new ConfigurationError(
                `Unknown group: ${groupName}`
            );
        }

        if (!limit) return [...group];

        const selected = group.filter(
            host => host.name === limit
        );

        if (selected.length === 0) {
            throw new ConfigurationError(
                `Host ${limit} is not in group ${groupName}`
            );
        }

        return selected;
    }
}

class VariableContext {
    constructor(groupVars, hostVars, playVars, extraVars) {
        // Later layers override earlier layers.
        this.values = Object.freeze(
            Object.assign(
                Object.create(null),
                groupVars,
                hostVars,
                playVars,
                extraVars
            )
        );
    }

    get(name) {
        if (!Object.hasOwn(this.values, name)) {
            throw new ConfigurationError(
                `Undefined variable: ${name}`
            );
        }

        return this.values[name];
    }

    render(value) {
        if (typeof value === "string") {
            return value.replace(
                /\{\{\s*([a-zA-Z_][a-zA-Z0-9_]*)\s*\}\}/g,
                (_, variable) => String(this.get(variable))
            );
        }

        if (Array.isArray(value)) {
            return value.map(item => this.render(item));
        }

        if (value && typeof value === "object") {
            return Object.fromEntries(
                Object.entries(value).map(([key, item]) => [
                    key,
                    this.render(item)
                ])
            );
        }

        return value;
    }
}

class AutomationTask {
    constructor({ name, module, args, notify = [] }) {
        if (!name || !name.trim()) {
            throw new ConfigurationError(
                "Task name is required"
            );
        }

        if (!MODULES.has(module)) {
            throw new ConfigurationError(
                `Unsupported module: ${module}`
            );
        }

        if (!args || typeof args !== "object" || Array.isArray(args)) {
            throw new ConfigurationError(
                `Invalid arguments for ${name}`
            );
        }

        this.name = name;
        this.module = module;
        this.args = Object.freeze({ ...args });
        this.notify = Object.freeze([...notify]);
    }
}

class AutomationEngine extends EventEmitter {
    constructor({ inventory, playbook, checkMode = false }) {
        super();

        this.inventory = inventory;
        this.playbook = playbook;
        this.checkMode = checkMode;

        this.machineState = new Map();
        this.results = [];
        this.notifications = new Map();

        this.validatePlaybook();
    }

    validatePlaybook() {
        if (!this.playbook.name || !this.playbook.hosts) {
            throw new ConfigurationError(
                "Playbook name and target group are required"
            );
        }

        if (!Array.isArray(this.playbook.tasks)) {
            throw new ConfigurationError(
                "Playbook tasks must be an array"
            );
        }

        if (this.playbook.tasks.length === 0) {
            throw new ConfigurationError(
                "Playbook contains no tasks"
            );
        }

        const handlerNames = new Set();

        for (const handler of this.playbook.handlers || []) {
            if (handlerNames.has(handler.name)) {
                throw new ConfigurationError(
                    `Duplicate handler: ${handler.name}`
                );
            }

            handlerNames.add(handler.name);
        }

        for (const task of this.playbook.tasks) {
            for (const handler of task.notify) {
                if (!handlerNames.has(handler)) {
                    throw new ConfigurationError(
                        `Unknown handler: ${handler}`
                    );
                }
            }
        }
    }

    key(host, module, resource) {
        return `${host.name}:${module}:${resource}`;
    }

    async executeModule(host, task) {
        const args = task.args;

        switch (task.module) {
            case "package": {
                if (
                    typeof args.name !== "string" ||
                    !args.name.trim()
                ) {
                    throw new TaskExecutionError(
                        "Package name is required"
                    );
                }

                const key = this.key(host, "package", args.name);
                const current = this.machineState.get(key) || {
                    installed: false
                };

                const desired = args.state === "present";

                if (args.state !== "present" && args.state !== "absent") {
                    throw new TaskExecutionError(
                        "Package state must be present or absent"
                    );
                }

                const changed = current.installed !== desired;

                if (changed && !this.checkMode) {
                    this.machineState.set(key, {
                        installed: desired
                    });
                }

                return { changed, message: "Package state evaluated" };
            }

            case "service": {
                if (!args.name || !["started", "stopped"].includes(args.state)) {
                    throw new TaskExecutionError(
                        "Invalid service configuration"
                    );
                }

                const key = this.key(host, "service", args.name);
                const current = this.machineState.get(key) || {
                    running: false,
                    enabled: false
                };

                const desired = {
                    running: args.state === "started",
                    enabled: Boolean(args.enabled)
                };

                const changed =
                    current.running !== desired.running ||
                    current.enabled !== desired.enabled;

                if (changed && !this.checkMode) {
                    this.machineState.set(key, desired);
                }

                return { changed, message: "Service evaluated" };
            }

            case "file": {
                if (
                    typeof args.path !== "string" ||
                    !path.posix.isAbsolute(args.path)
                ) {
                    throw new TaskExecutionError(
                        "File path must be absolute"
                    );
                }

                if (!["directory", "file", "absent"].includes(args.state)) {
                    throw new TaskExecutionError(
                        "Invalid file state"
                    );
                }

                const key = this.key(host, "file", args.path);
                const desired = {
                    state: args.state,
                    mode: args.mode || "0644"
                };

                const previous = this.machineState.get(key);
                const changed =
                    JSON.stringify(previous) !== JSON.stringify(desired);

                if (changed && !this.checkMode) {
                    this.machineState.set(key, desired);
                }

                return { changed, message: "File state evaluated" };
            }

            case "copy": {
                if (
                    typeof args.dest !== "string" ||
                    !path.posix.isAbsolute(args.dest)
                ) {
                    throw new TaskExecutionError(
                        "Copy destination must be absolute"
                    );
                }

                const key = this.key(host, "copy", args.dest);
                const desired = String(args.content ?? "");
                const changed = this.machineState.get(key) !== desired;

                if (changed && !this.checkMode) {
                    this.machineState.set(key, desired);
                }

                return { changed, message: "File content evaluated" };
            }

            case "debug":
                return {
                    changed: false,
                    message: String(args.msg ?? "")
                };

            default:
                throw new TaskExecutionError(
                    `Unsupported module: ${task.module}`
                );
        }
    }

    async runTask(host, task, variables) {
        const rendered = variables.render(task.args);

        try {
            const result = await this.executeModule(
                host,
                { ...task, args: rendered }
            );

            const status = result.changed
                ? TaskStatus.CHANGED
                : TaskStatus.OK;

            const record = {
                host: host.name,
                task: task.name,
                status,
                message: result.message
            };

            this.results.push(record);
            this.emit("task-completed", record);

            if (result.changed) {
                for (const handler of task.notify) {
                    this.notifications.set(
                        `${host.name}:${handler}`,
                        { host, handler }
                    );
                }
            }

            return record;
        } catch (error) {
            const record = {
                host: host.name,
                task: task.name,
                status: TaskStatus.FAILED,
                message: error.message
            };

            this.results.push(record);
            this.emit("task-failed", record);

            throw new TaskExecutionError(
                `${host.name}: ${task.name}: ${error.message}`
            );
        }
    }

    async runHandlers() {
        const handlerMap = new Map(
            (this.playbook.handlers || []).map(handler => [
                handler.name,
                handler
            ])
        );

        for (const { host, handler: name } of this.notifications.values()) {
            const handler = handlerMap.get(name);

            if (!handler) {
                throw new ConfigurationError(
                    `Handler not found: ${name}`
                );
            }

            await this.runTask(
                host,
                handler,
                this.variablesFor(host)
            );
        }

        this.notifications.clear();
    }

    variablesFor(host) {
        return new VariableContext(
            this.playbook.groupVars || {},
            host.variables || {},
            this.playbook.vars || {},
            this.playbook.extraVars || {}
        );
    }

    async run({ limit = null } = {}) {
        const hosts = this.inventory.select(
            this.playbook.hosts,
            limit
        );

        this.emit("play-started", {
            name: this.playbook.name,
            hosts: hosts.map(host => host.name),
            checkMode: this.checkMode
        });

        for (const host of hosts) {
            for (const task of this.playbook.tasks) {
                await this.runTask(
                    host,
                    task,
                    this.variablesFor(host)
                );
            }
        }

        await this.runHandlers();

        const failed = this.results.some(
            result => result.status === TaskStatus.FAILED
        );

        const report = {
            playbook: this.playbook.name,
            checkMode: this.checkMode,
            taskCount: this.results.length,
            results: this.results,
            success: !failed
        };

        this.emit("play-completed", report);

        return report;
    }
}

async function saveReport(report) {
    const output = path.resolve("ansible-report.json");

    await fs.writeFile(
        output,
        JSON.stringify(report, null, 2) + "\n",
        { encoding: "utf8", mode: 0o600 }
    );

    return output;
}

function createDemo() {
    const inventory = new Inventory({
        webservers: [
            {
                name: "web01",
                address: "192.0.2.10",
                port: 22,
                variables: { server_role: "primary" }
            },
            {
                name: "web02",
                address: "192.0.2.11",
                port: 22,
                variables: { server_role: "secondary" }
            }
        ],
        database: [
            {
                name: "db01",
                address: "192.0.2.20",
                port: 2222,
                variables: { server_role: "database" }
            }
        ]
    });

    const playbook = {
        name: "Configure web infrastructure",
        hosts: "webservers",

        groupVars: {
            deployment_environment: "development"
        },

        vars: {
            web_package: "nginx",
            web_service: "nginx",
            application_directory: "/opt/ansible-demo",
            deployment_environment: "production"
        },

        extraVars: {},

        tasks: [
            new AutomationTask({
                name: "Install Nginx",
                module: "package",
                args: {
                    name: "{{ web_package }}",
                    state: "present"
                },
                notify: ["Restart Nginx"]
            }),

            new AutomationTask({
                name: "Ensure Nginx is running",
                module: "service",
                args: {
                    name: "{{ web_service }}",
                    state: "started",
                    enabled: true
                }
            }),

            new AutomationTask({
                name: "Create application directory",
                module: "file",
                args: {
                    path: "{{ application_directory }}",
                    state: "directory",
                    mode: "0755"
                }
            }),

            new AutomationTask({
                name: "Deploy application configuration",
                module: "copy",
                args: {
                    dest: "{{ application_directory }}/application.conf",
                    content:
                        "environment={{ deployment_environment }}\n" +
                        "role={{ server_role }}\n",
                }
            }),

            new AutomationTask({
                name: "Show host details",
                module: "debug",
                args: {
                    msg: "Configured {{ server_role }} host"
                }
            })
        ],

        handlers: [
            new AutomationTask({
                name: "Restart Nginx",
                module: "service",
                args: {
                    name: "nginx",
                    state: "started",
                    enabled: true
                }
            })
        ]
    };

    return { inventory, playbook };
}

async function main() {
    const args = process.argv.slice(2);
    const checkMode = args.includes("--check");

    const limitIndex = args.indexOf("--limit");
    const limit = limitIndex >= 0
        ? args[limitIndex + 1]
        : null;

    if (
        limitIndex >= 0 &&
        (!limit || limit.startsWith("--"))
    ) {
        throw new ConfigurationError(
            "--limit requires a host name"
        );
    }

    const { inventory, playbook } = createDemo();

    const engine = new AutomationEngine({
        inventory,
        playbook,
        checkMode
    });

    engine.on("task-completed", event => {
        console.log(
            `[${event.status.toUpperCase()}] ${event.host}: ${event.task}`
        );
    });

    engine.on("task-failed", event => {
        console.error(
            `[FAILED] ${event.host}: ${event.message}`
        );
    });

    const report = await engine.run({ limit });

    const reportPath = await saveReport(report);

    console.log("\nExecution report:");
    console.log(JSON.stringify(report, null, 2));
    console.log(`\nReport saved to ${reportPath}`);

    if (!report.success) {
        process.exitCode = 1;
    }
}

main().catch(error => {
    console.error(`Automation failed: ${error.message}`);
    process.exitCode = 1;
});
