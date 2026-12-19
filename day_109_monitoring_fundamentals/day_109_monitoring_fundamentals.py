#!/usr/bin/env python3
"""
Day 109: Monitoring Fundamentals
Collect infrastructure and application measurements, compare them with warning and critical thresholds, and turn raw telemetry into actionable health signals.

This is a deterministic, dependency-free learning simulator. It uses
representative sample data; it does not connect to a production cloud account.
Run: python day_109_monitoring_fundamentals.py
"""
from __future__ import annotations
import argparse
import json
import math
import sys
from collections import Counter, defaultdict
from typing import Any

DATA = json.loads(r'''{
    "day": 109,
    "slug": "monitoring_fundamentals",
    "title": "Monitoring Fundamentals",
    "mode": "monitoring",
    "tools": "Prometheus",
    "objective": "Collect infrastructure and application measurements, compare them with warning and critical thresholds, and turn raw telemetry into actionable health signals.",
    "concepts": [
        "metrics, labels, and time series",
        "scrape and collection intervals",
        "CPU, memory, disk, latency, and error-rate indicators",
        "warning versus critical thresholds",
        "availability indicators",
        "alert fatigue and actionable alerts"
    ],
    "records": [
        {
            "name": "api-cpu-utilization",
            "group": "compute",
            "observed": 82,
            "threshold": 75,
            "status": "WARNING",
            "detail": "CPU is above the warning threshold but below the critical threshold.",
            "unit": "percent",
            "direction": "LOWER_BETTER",
            "warning": 75,
            "critical": 90
        },
        {
            "name": "worker-memory-utilization",
            "group": "compute",
            "observed": 71,
            "threshold": 80,
            "status": "NORMAL",
            "detail": "Memory headroom is adequate.",
            "unit": "percent",
            "direction": "LOWER_BETTER",
            "warning": 80,
            "critical": 92
        },
        {
            "name": "persistent-disk-utilization",
            "group": "storage",
            "observed": 88,
            "threshold": 80,
            "status": "WARNING",
            "detail": "Disk usage requires capacity planning before it reaches the critical limit.",
            "unit": "percent",
            "direction": "LOWER_BETTER",
            "warning": 80,
            "critical": 95
        },
        {
            "name": "api-p95-latency",
            "group": "application",
            "observed": 260,
            "threshold": 200,
            "status": "WARNING",
            "detail": "95th percentile latency is above the service target.",
            "unit": "milliseconds",
            "direction": "LOWER_BETTER",
            "warning": 200,
            "critical": 400
        },
        {
            "name": "api-error-rate",
            "group": "application",
            "observed": 0.7,
            "threshold": 1,
            "status": "NORMAL",
            "detail": "Error rate remains below the warning threshold.",
            "unit": "percent",
            "direction": "LOWER_BETTER",
            "warning": 1,
            "critical": 3
        },
        {
            "name": "service-availability",
            "group": "reliability",
            "observed": 99.97,
            "threshold": 99.9,
            "status": "NORMAL",
            "detail": "Availability is above the 99.9 percent objective.",
            "unit": "percent",
            "direction": "HIGHER_BETTER",
            "warning": 99.9,
            "critical": 99.5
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
