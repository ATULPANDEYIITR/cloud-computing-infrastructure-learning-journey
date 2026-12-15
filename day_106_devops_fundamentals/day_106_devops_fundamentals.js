"use strict";

/**
 * DevOps Fundamentals: Lifecycle Readiness and Feedback Simulator.
 *
 * Demonstrates:
 * - Collaboration and independent code review
 * - Build, testing, and security automation
 * - Release and deployment gates
 * - Operational health monitoring
 * - Continuous feedback and improvement
 *
 * Run:
 * node devops_fundamentals.js
 */

const VALID_ID = /^[A-Za-z0-9_-]{1,64}$/;

function validateChange(change) {
    if (!change || typeof change !== "object" || Array.isArray(change)) {
        throw new TypeError("Change must be an object.");
    }

    for (const field of ["changeId", "service"]) {
        if (
            typeof change[field] !== "string" ||
            !VALID_ID.test(change[field])
        ) {
            throw new Error(`Invalid ${field}.`);
        }
    }

    for (const field of ["owner", "reviewer"]) {
        if (
            typeof change[field] !== "string" ||
            change[field].trim().length === 0 ||
            change[field].length > 100
        ) {
            throw new Error(`Invalid ${field}.`);
        }
    }

    if (
        change.owner.trim().toLowerCase() ===
        change.reviewer.trim().toLowerCase()
    ) {
        throw new Error("Independent review is required.");
    }

    const booleanFields = [
        "buildPassed",
        "testsPassed",
        "securityPassed",
        "approved",
        "deploymentHealthy"
    ];

    for (const field of booleanFields) {
        if (typeof change[field] !== "boolean") {
            throw new Error(`${field} must be a boolean.`);
        }
    }

    if (
        !Number.isSafeInteger(change.feedbackCount) ||
        change.feedbackCount < 0 ||
        change.feedbackCount > 1000000
    ) {
        throw new Error("Invalid feedback count.");
    }
}

function evaluateChange(change) {
    validateChange(change);

    const lifecycle = {
        plan: "COMPLETED",
        code: "COMPLETED",
        build: change.buildPassed ? "PASSED" : "FAILED",
        test: change.testsPassed ? "PASSED" : "FAILED",
        security: change.securityPassed ? "PASSED" : "FAILED",
        review: change.approved ? "APPROVED" : "PENDING",
        release: "PENDING",
        deploy: "PENDING",
        operate: "PENDING",
        monitor: "PENDING"
    };

    const blockers = [];

    const gates = [
        ["build", change.buildPassed],
        ["tests", change.testsPassed],
        ["security", change.securityPassed],
        ["approval", change.approved]
    ];

    for (const [name, passed] of gates) {
        if (!passed) {
            blockers.push(`${name} gate failed or incomplete`);
        }
    }

    let deploymentStatus = "BLOCKED";

    if (blockers.length === 0) {
        lifecycle.release = "READY";

        if (change.deploymentHealthy) {
            deploymentStatus = "SUCCESS";
            lifecycle.deploy = "COMPLETED";
            lifecycle.operate = "ACTIVE";
            lifecycle.monitor = "HEALTHY";
        } else {
            deploymentStatus = "ROLLED_BACK";
            lifecycle.deploy = "ROLLED_BACK";
            lifecycle.operate = "PREVIOUS VERSION ACTIVE";
            lifecycle.monitor = "UNHEALTHY";
            blockers.push("Deployment health check failed.");
        }
    }

    const improvementRequired = change.feedbackCount > 0;

    const feedbackAction = improvementRequired
        ? `${change.feedbackCount} feedback item(s) require analysis and prioritization.`
        : "No feedback items reported.";

    let overallStatus = "BLOCKED";

    if (deploymentStatus === "SUCCESS") {
        overallStatus = "SUCCESS";
    } else if (deploymentStatus === "ROLLED_BACK") {
        overallStatus = "ROLLBACK_REQUIRED";
    }

    return {
        change: {
            change_id: change.changeId,
            service: change.service,
            owner: change.owner,
            reviewer: change.reviewer
        },
        devops_lifecycle: lifecycle,
        collaboration: {
            independent_review: true,
            owner: change.owner,
            reviewer: change.reviewer
        },
        automation: {
            build: change.buildPassed,
            testing: change.testsPassed,
            security_scanning: change.securityPassed,
            automated_deployment_health_check: change.deploymentHealthy
        },
        deployment_status: deploymentStatus,
        overall_status: overallStatus,
        feedback_loop: {
            feedback_count: change.feedbackCount,
            improvement_required: improvementRequired,
            action: feedbackAction
        },
        blockers,
        next_action:
            deploymentStatus === "SUCCESS"
                ? "Continue monitoring and collect operational feedback."
                : "Investigate failures, resolve blockers, and repeat the lifecycle."
    };
}

function main() {
    const sampleChange = {
        changeId: "CHG-1001",
        service: "payment-api",
        owner: "developer-01",
        reviewer: "reviewer-01",
        buildPassed: true,
        testsPassed: true,
        securityPassed: true,
        approved: true,
        deploymentHealthy: true,
        feedbackCount: 3
    };

    try {
        const result = evaluateChange(sampleChange);
        process.stdout.write(JSON.stringify(result, null, 4) + "\n");
    } catch (error) {
        process.stderr.write(
            JSON.stringify({ error: error.message }, null, 4) + "\n"
        );
        process.exitCode = 1;
    }
}

if (require.main === module) {
    main();
}

module.exports = {
    validateChange,
    evaluateChange
};
