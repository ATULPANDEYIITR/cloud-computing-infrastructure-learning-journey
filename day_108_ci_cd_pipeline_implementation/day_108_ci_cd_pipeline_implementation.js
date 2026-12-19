"use strict";
/**
 * Day 108: CI/CD Pipeline Implementation
 * Implement an end-to-end delivery pipeline that validates source code, builds a container image, scans it, publishes an immutable artifact, and deploys only after required quality gates pass.
 * Dependency-free Node.js scenario simulator. Sample data only.
 * Run: node day_108_ci_cd_pipeline_implementation.js
 */
const DATA = {
    "day": 108,
    "slug": "ci_cd_pipeline_implementation",
    "title": "CI/CD Pipeline Implementation",
    "mode": "pipeline",
    "tools": "GitHub Actions, Docker",
    "objective": "Implement an end-to-end delivery pipeline that validates source code, builds a container image, scans it, publishes an immutable artifact, and deploys only after required quality gates pass.",
    "concepts": [
        "workflow triggers and runners",
        "job dependencies and stage ordering",
        "unit and integration tests",
        "container image build and tagging",
        "image vulnerability scanning",
        "registry authentication and publishing",
        "deployment gates, environments, and rollback"
    ],
    "records": [
        {
            "name": "source-validation",
            "group": "quality-gate",
            "observed": 1,
            "threshold": 1,
            "status": "PASS",
            "detail": "Checkout, dependency lockfile, and source validation completed.",
            "sequence": 1,
            "requires": []
        },
        {
            "name": "unit-tests",
            "group": "testing",
            "observed": 128,
            "threshold": 128,
            "status": "PASS",
            "detail": "128 unit tests passed; no test was skipped.",
            "sequence": 2,
            "requires": [
                "source-validation"
            ]
        },
        {
            "name": "dependency-audit",
            "group": "security",
            "observed": 0,
            "threshold": 0,
            "status": "PASS",
            "detail": "No blocking dependency advisories in the illustrative scan.",
            "sequence": 3,
            "requires": [
                "unit-tests"
            ]
        },
        {
            "name": "docker-build",
            "group": "container",
            "observed": 1,
            "threshold": 1,
            "status": "PASS",
            "detail": "Built image with immutable commit identifier tag.",
            "sequence": 4,
            "requires": [
                "dependency-audit"
            ]
        },
        {
            "name": "image-scan",
            "group": "security",
            "observed": 0,
            "threshold": 0,
            "status": "PASS",
            "detail": "No critical image findings in the illustrative scan.",
            "sequence": 5,
            "requires": [
                "docker-build"
            ]
        },
        {
            "name": "publish-and-deploy-staging",
            "group": "release",
            "observed": 1,
            "threshold": 1,
            "status": "PASS",
            "detail": "Published image digest and deployed to staging after all gates passed.",
            "sequence": 6,
            "requires": [
                "image-scan"
            ]
        }
    ]
};

function validateDataset(data) {
    if (!Array.isArray(data.records) || data.records.length === 0) {
        throw new Error("Dataset requires at least one record.");
    }
    const seen = new Set();
    for (const row of data.records) {
        if (typeof row.name !== "string" || !row.name.trim()) {
            throw new Error("Every record requires a name.");
        }
        if (seen.has(row.name)) throw new Error(`Duplicate record: ${row.name}`);
        seen.add(row.name);
        for (const field of ["observed", "threshold"]) {
            if (typeof row[field] !== "number" || !Number.isFinite(row[field])) {
                throw new Error(`${row.name}: ${field} must be finite.`);
            }
        }
        if (typeof row.status !== "string") throw new Error(`${row.name}: invalid status.`);
    }
}
function countBy(rows, selector) {
    const result = {};
    for (const row of rows) {
        const key = selector(row);
        result[key] = (result[key] || 0) + 1;
    }
    return result;
}
function analyzePipeline(rows) {
    const completed = new Set();
    const blocked = [];
    [...rows].sort((a, b) => (a.sequence || 0) - (b.sequence || 0)).forEach(row => {
        const missing = (row.requires || []).filter(dep => !completed.has(dep));
        if (missing.length || !["PASS", "SUCCESS"].includes(row.status)) {
            blocked.push({ stage: row.name, missing });
        } else completed.add(row.name);
    });
    return { completed_stages: completed.size, blocked_stages: blocked,
             release_allowed: completed.size === rows.length };
}
function analyzeMonitoring(rows) {
    const findings = [];
    const counts = {};
    for (const row of rows) {
        const warning = row.warning ?? row.threshold;
        const critical = row.critical ?? warning;
        let level;
        if (row.direction === "HIGHER_BETTER") {
            level = row.observed <= critical ? "CRITICAL" :
                row.observed <= warning ? "WARNING" : "NORMAL";
        } else if (row.direction === "LOWER_BETTER" || !row.direction) {
            level = row.observed >= critical ? "CRITICAL" :
                row.observed >= warning ? "WARNING" : "NORMAL";
        } else throw new Error(`Unsupported direction: ${row.direction}`);
        counts[level] = (counts[level] || 0) + 1;
        findings.push({ name: row.name, observed: row.observed, unit: row.unit, level });
    }
    return { counts, findings };
}
function analyzeLogging(rows) {
    const severity = countBy(rows, row => row.severity || row.status);
    const byService = countBy(rows, row => row.service || row.group);
    const correlations = {};
    for (const row of rows) {
        const id = row.correlation_id || "unassigned";
        (correlations[id] ||= []).push(row.name);
    }
    return { severity, by_service: byService, correlations,
             error_count: (severity.ERROR || 0) + (severity.FATAL || 0) };
}
function analyzeTracing(rows) {
    const ids = new Set(rows.map(row => row.span_id));
    const orphans = [], slow = [];
    for (const row of rows) {
        if (row.parent_id && !ids.has(row.parent_id)) orphans.push(row.name);
        if (row.observed > row.threshold) {
            slow.push({ service: row.service, span: row.name, duration_ms: row.observed });
        }
    }
    return { span_count: rows.length, orphan_spans: orphans, slow_spans: slow,
             slowest_span_ms: Math.max(...rows.map(row => row.observed)) };
}
function analyzeSre(rows, data) {
    const services = rows.map(row => {
        const good = row.good_requests, total = row.total_requests;
        const target = row.target_pct ?? data.target_pct ?? 99.9;
        if (!Number.isFinite(total) || total <= 0 || good < 0 || good > total) {
            throw new Error(`${row.name}: invalid request counts.`);
        }
        const sli = 100 * good / total;
        const allowedBad = total * (1 - target / 100);
        const actualBad = total - good;
        return { service: row.name, sli_pct: Number(sli.toFixed(5)),
                 target_pct: target,
                 error_budget_remaining: Number((allowedBad - actualBad).toFixed(2)),
                 objective_met: sli >= target };
    });
    return { window_days: data.window_days || 30, services };
}
function analyze(data) {
    const handlers = { pipeline: analyzePipeline, monitoring: analyzeMonitoring,
        logging: analyzeLogging, tracing: analyzeTracing };
    if (data.mode === "sre") return analyzeSre(data.records, data);
    const handler = handlers[data.mode];
    if (!handler) throw new Error(`No analyzer for mode ${data.mode}`);
    return handler(data.records);
}
function main() {
    try {
        validateDataset(DATA);
        const result = analyze(DATA);
        console.log(`DAY ${String(DATA.day).padStart(3, "0")} | ${DATA.title}`);
        console.log(DATA.objective);
        console.log("-".repeat(72));
        console.log(JSON.stringify(result, null, 2));
        console.log("\nRecord detail:");
        for (const row of DATA.records) {
            console.log(`- ${row.name} [${row.status}] ${row.detail}`);
        }
        const problem = DATA.records.some(row =>
            ["FAIL", "FAILED", "ERROR", "FATAL", "CRITICAL"].includes(row.status));
        console.log("\nScenario result:", problem ? "ACTION REQUIRED" : "REVIEW COMPLETE");
        if (process.argv.includes("--strict") && problem) process.exitCode = 1;
    } catch (error) {
        console.error("Input or analysis error:", error.message);
        process.exitCode = 2;
    }
}
main();
