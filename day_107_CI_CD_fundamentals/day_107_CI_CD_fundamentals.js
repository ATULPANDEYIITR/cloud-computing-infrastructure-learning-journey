"use strict";

/**
 * CI/CD Pipeline Simulator
 * Demonstrates build, automated testing, packaging,
 * deployment, and pipeline reporting.
 */

const crypto = require("crypto");
const fs = require("fs");
const path = require("path");

class CICDPipeline {
    static VALID_ENVIRONMENTS = [
        "development",
        "staging",
        "production"
    ];

    constructor(environment = "staging", failTests = false) {
        if (!CICDPipeline.VALID_ENVIRONMENTS.includes(environment)) {
            throw new Error("Invalid deployment environment.");
        }

        this.pipelineId = crypto.randomUUID();
        this.environment = environment;
        this.failTests = failTests;
        this.status = "PENDING";
        this.stages = [];
        this.artifact = null;
    }

    log(message) {
        console.log(
            `[${new Date().toISOString()}] ${message}`
        );
    }

    recordStage(name, status, message) {
        this.stages.push({
            name,
            status,
            message,
            timestamp: new Date().toISOString()
        });

        this.log(`${name}: ${status} - ${message}`);
    }

    build() {
        try {
            const source = {
                application: "demo-application",
                version: "1.0.0",
                environment: this.environment
            };

            const content = JSON.stringify(source);

            const checksum = crypto
                .createHash("sha256")
                .update(content)
                .digest("hex");

            this.artifact = {
                name: "application-1.0.0.json",
                checksum,
                content: source
            };

            this.recordStage(
                "BUILD",
                "SUCCESS",
                `Artifact created. SHA256: ${checksum}`
            );

        } catch (error) {
            this.recordStage("BUILD", "FAILED", error.message);
            throw new Error("Build failed.");
        }
    }

    test() {
        if (!this.artifact) {
            throw new Error("Testing requires a successful build.");
        }

        const tests = {
            unit_test: !this.failTests,
            integration_test: true,
            security_check: true,
            configuration_check: true
        };

        const passed = Object.values(tests)
            .filter(Boolean).length;

        const total = Object.keys(tests).length;

        if (passed !== total) {
            this.recordStage(
                "TEST",
                "FAILED",
                `${passed}/${total} checks passed.`
            );

            throw new Error("Automated tests failed.");
        }

        this.recordStage(
            "TEST",
            "SUCCESS",
            `All ${total} automated checks passed.`
        );
    }

    package() {
        if (!this.artifact) {
            throw new Error("Packaging requires a build.");
        }

        this.artifact.package_status = "READY";

        this.recordStage(
            "PACKAGE",
            "SUCCESS",
            "Application artifact packaged successfully."
        );
    }

    deploy() {
        if (!this.artifact ||
            this.artifact.package_status !== "READY") {
            throw new Error("Deployment blocked: artifact not ready.");
        }

        this.artifact.deployment = {
            environment: this.environment,
            status: "DEPLOYED"
        };

        this.recordStage(
            "DEPLOY",
            "SUCCESS",
            `Application deployed to ${this.environment}.`
        );
    }

    generateReport() {
        const report = {
            pipeline_id: this.pipelineId,
            environment: this.environment,
            status: this.status,
            stages: this.stages,
            artifact: this.artifact
        };

        const output = path.resolve("cicd_report.json");

        try {
            fs.writeFileSync(
                output,
                JSON.stringify(report, null, 4),
                { encoding: "utf8", mode: 0o600 }
            );

            this.log(`Report saved: ${output}`);

        } catch (error) {
            console.error("Report generation failed:", error.message);
        }
    }

    run() {
        this.status = "RUNNING";

        this.log(`Pipeline started: ${this.pipelineId}`);

        try {
            this.build();
            this.test();
            this.package();
            this.deploy();

            this.status = "SUCCESS";

        } catch (error) {
            this.status = "FAILED";
            this.log(`Pipeline stopped: ${error.message}`);

        } finally {
            this.generateReport();
        }

        return this.status;
    }
}

function main() {
    const args = process.argv.slice(2);

    let environment = "staging";
    let failTests = false;

    for (let i = 0; i < args.length; i++) {
        if (args[i] === "--environment") {
            if (!args[i + 1]) {
                throw new Error("Missing environment value.");
            }

            environment = args[++i];

        } else if (args[i] === "--fail-tests") {
            failTests = true;

        } else {
            throw new Error(`Unknown argument: ${args[i]}`);
        }
    }

    const pipeline = new CICDPipeline(environment, failTests);
    const status = pipeline.run();

    console.log("\n========== PIPELINE SUMMARY ==========");
    console.log("Pipeline ID :", pipeline.pipelineId);
    console.log("Environment :", pipeline.environment);
    console.log("Status      :", status);
    console.log("Stages      :", pipeline.stages.length);
    console.log("======================================");

    process.exitCode = status === "SUCCESS" ? 0 : 1;
}

try {
    main();
} catch (error) {
    console.error("Configuration error:", error.message);
    process.exitCode = 2;
}
