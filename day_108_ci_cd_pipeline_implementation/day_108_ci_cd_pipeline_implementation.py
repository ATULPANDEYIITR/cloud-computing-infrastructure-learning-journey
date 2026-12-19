#!/usr/bin/env python3
"""
Day 108: CI/CD Pipeline Implementation
Implement an end-to-end delivery pipeline that validates source code, builds a container image, scans it, publishes an immutable artifact, and deploys only after required quality gates pass.

This is a deterministic, dependency-free learning simulator. It uses
representative sample data; it does not connect to a production cloud account.
Run: python day_108_ci_cd_pipeline_implementation.py
"""
from __future__ import annotations
import argparse
import json
import math
import sys
from collections import Counter, defaultdict
from typing import Any

DATA = json.loads(r'''{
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
}''')

def validate_dataset(data: dict[str, Any]) -> None:
    """Reject malformed records before calculating operational conclusions."""
    if not isinstance(data.get("records"), list) or not data["records"]:
        raise ValueError("The dataset must contain at least one record.")
    seen = set()
    for row in data["records"]:
        name = row.get("name")
        if not isinstance(name, str) or not name.strip():
            raise ValueError("Every record requires a non-empty name.")
        if name in seen:
            raise ValueError(f"Duplicate record name: {name}")
        seen.add(name)
        for field in ("observed", "threshold"):
            value = row.get(field)
            if not isinstance(value, (int, float)) or not math.isfinite(value):
                raise ValueError(f"{name}: {field} must be a finite number.")
        if not isinstance(row.get("status"), str):
            raise ValueError(f"{name}: status must be text.")

def analyze_pipeline(rows: list[dict[str, Any]]) -> dict[str, Any]:
    """Check execution order and prerequisites, as a CI runner would."""
    completed = set()
    blocked = []
    for row in sorted(rows, key=lambda item: item.get("sequence", 0)):
        missing = [dependency for dependency in row.get("requires", [])
                   if dependency not in completed]
        if missing or row["status"] not in {"PASS", "SUCCESS"}:
            blocked.append({"stage": row["name"], "missing": missing})
        else:
            completed.add(row["name"])
    return {"completed_stages": len(completed), "blocked_stages": blocked,
            "release_allowed": len(completed) == len(rows)}

def analyze_monitoring(rows: list[dict[str, Any]]) -> dict[str, Any]:
    """Classify each metric using its direction and warning/critical limits."""
    counts = Counter()
    findings = []
    for row in rows:
        value = row["observed"]
        warning = row.get("warning", row["threshold"])
        critical = row.get("critical", warning)
        direction = row.get("direction", "LOWER_BETTER")
        if direction == "LOWER_BETTER":
            level = "CRITICAL" if value >= critical else (
                "WARNING" if value >= warning else "NORMAL")
        elif direction == "HIGHER_BETTER":
            level = "CRITICAL" if value <= critical else (
                "WARNING" if value <= warning else "NORMAL")
        else:
            raise ValueError(f"Unsupported metric direction: {direction}")
        counts[level] += 1
        findings.append((row["name"], value, row.get("unit", ""), level))
    return {"counts": dict(counts), "findings": findings}

def analyze_logging(rows: list[dict[str, Any]]) -> dict[str, Any]:
    """Aggregate severity and correlate related records without exposing secrets."""
    severity = Counter(row.get("severity", row["status"]) for row in rows)
    by_service = Counter(row.get("service", row["group"]) for row in rows)
    correlations = defaultdict(list)
    for row in rows:
        correlations[row.get("correlation_id", "unassigned")].append(row["name"])
    return {"severity": dict(severity), "by_service": dict(by_service),
            "correlations": dict(correlations),
            "error_count": severity.get("ERROR", 0) + severity.get("FATAL", 0)}

def analyze_tracing(rows: list[dict[str, Any]]) -> dict[str, Any]:
    """Check span-parent integrity and identify latency hotspots."""
    span_ids = {row.get("span_id") for row in rows}
    orphans = []
    slow = []
    for row in rows:
        parent = row.get("parent_id")
        if parent is not None and parent not in span_ids:
            orphans.append(row["name"])
        if row["observed"] > row["threshold"]:
            slow.append((row["service"], row["name"], row["observed"]))
    return {"span_count": len(rows), "orphan_spans": orphans,
            "slow_spans": slow,
            "slowest_span_ms": max((row["observed"] for row in rows), default=0)}

def analyze_sre(rows: list[dict[str, Any]]) -> dict[str, Any]:
    """Calculate SLI and remaining error budget from good and total events."""
    results = []
    for row in rows:
        good, total = row["good_requests"], row["total_requests"]
        target = row.get("target_pct", DATA.get("target_pct", 99.9))
        if total <= 0 or good < 0 or good > total:
            raise ValueError(f"{row['name']}: invalid request counts.")
        sli = 100.0 * good / total
        allowed_bad = total * (1.0 - target / 100.0)
        actual_bad = total - good
        remaining = allowed_bad - actual_bad
        results.append({"service": row["name"], "sli_pct": round(sli, 5),
                        "target_pct": target, "error_budget_remaining": round(remaining, 2),
                        "objective_met": sli >= target})
    return {"window_days": DATA.get("window_days", 30), "services": results}

def analyze(data: dict[str, Any]) -> dict[str, Any]:
    mode, rows = data["mode"], data["records"]
    handlers = {"pipeline": analyze_pipeline, "monitoring": analyze_monitoring,
                "logging": analyze_logging, "tracing": analyze_tracing,
                "sre": analyze_sre}
    return handlers[mode](rows)

def main() -> int:
    parser = argparse.ArgumentParser(description=DATA["title"])
    parser.add_argument("--strict", action="store_true",
                        help="Return exit code 1 when the scenario contains a warning or failure.")
    args = parser.parse_args()
    try:
        validate_dataset(DATA)
        result = analyze(DATA)
        print(f"DAY {DATA['day']:03d} | {DATA['title']}")
        print(DATA["objective"])
        print("-" * 72)
        for key, value in result.items():
            print(f"{key}: {json.dumps(value, indent=2, sort_keys=True)}")
        print("\nRecord detail:")
        for row in DATA["records"]:
            print(f"- {row['name']} [{row['status']}] {row['detail']}")
        problem = any(row["status"] in {"FAIL", "FAILED", "ERROR", "FATAL", "CRITICAL"}
                      for row in DATA["records"])
        print("\nScenario result:", "ACTION REQUIRED" if problem else "REVIEW COMPLETE")
        return 1 if args.strict and problem else 0
    except (KeyError, TypeError, ValueError) as exc:
        print(f"Input or analysis error: {exc}", file=sys.stderr)
        return 2

if __name__ == "__main__":
    raise SystemExit(main())
