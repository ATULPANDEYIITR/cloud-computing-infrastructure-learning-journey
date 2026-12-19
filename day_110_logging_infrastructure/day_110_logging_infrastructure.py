#!/usr/bin/env python3
"""Day 110: Logging Infrastructure.

Models structured application logs, severity aggregation, and request correlation.
Sample data only. No log platform is contacted.
Run: python day_110_logging_infrastructure.py
"""
import argparse
import json
import sys
from collections import Counter, defaultdict

DATA = json.loads(r'''{
    "day": 110,
    "slug": "logging_infrastructure",
    "title": "Logging Infrastructure",
    "mode": "logging",
    "tools": "ELK Stack Concepts",
    "objective": "Design a structured logging workflow that aggregates events from distributed services, correlates related requests, supports severity-based investigation, and protects sensitive information.",
    "concepts": [
        "structured JSON log records",
        "severity and event taxonomy",
        "centralized collection and indexing",
        "correlation IDs across service boundaries",
        "retention, redaction, and role-based access"
    ],
    "records": [
        {
            "name": "gateway-request",
            "group": "gateway",
            "observed": 1,
            "threshold": 1,
            "status": "INFO",
            "detail": "Request accepted; route=/orders; sensitive fields omitted.",
            "severity": "INFO",
            "correlation_id": "corr-7f21",
            "service": "api-gateway"
        },
        {
            "name": "orders-db-retry",
            "group": "orders",
            "observed": 1,
            "threshold": 1,
            "status": "WARN",
            "detail": "Database request retried once after a transient timeout.",
            "severity": "WARN",
            "correlation_id": "corr-7f21",
            "service": "orders"
        },
        {
            "name": "payment-timeout",
            "group": "payments",
            "observed": 1,
            "threshold": 1,
            "status": "ERROR",
            "detail": "Payment provider exceeded timeout; token=[REDACTED].",
            "severity": "ERROR",
            "correlation_id": "corr-7f21",
            "service": "payments"
        },
        {
            "name": "inventory-health",
            "group": "inventory",
            "observed": 1,
            "threshold": 1,
            "status": "INFO",
            "detail": "Readiness probe succeeded.",
            "severity": "INFO",
            "correlation_id": "corr-91a0",
            "service": "inventory"
        },
        {
            "name": "consumer-recovered",
            "group": "events",
            "observed": 1,
            "threshold": 1,
            "status": "INFO",
            "detail": "Consumer resumed after broker reconnect.",
            "severity": "INFO",
            "correlation_id": "corr-45b2",
            "service": "event-consumer"
        }
    ]
}''')
VALID_LEVELS = {"DEBUG", "INFO", "WARN", "ERROR", "FATAL"}

def validate(rows):
    ids = set()
    for row in rows:
        if not row.get("name") or row["name"] in ids:
            raise ValueError("Log event names must be present and unique.")
        ids.add(row["name"])
        if row.get("severity") not in VALID_LEVELS:
            raise ValueError(f"Invalid severity for {row['name']}.")
        if not row.get("correlation_id"):
            raise ValueError(f"Missing correlation ID for {row['name']}.")
        if any(secret in row.get("detail", "").lower()
               for secret in ("password=", "secret=", "bearer ")):
            raise ValueError("Potential credential detected; redact before indexing.")

def analyze(rows):
    by_level = Counter(row["severity"] for row in rows)
    by_service = Counter(row["service"] for row in rows)
    correlated = defaultdict(list)
    for row in rows:
        correlated[row["correlation_id"]].append(row)
    incident_view = sorted(correlated.get("corr-7f21", []),
                           key=lambda item: item["name"])
    return by_level, by_service, correlated, incident_view

def main():
    parser = argparse.ArgumentParser(description=DATA["title"])
    parser.add_argument("--correlation-id", default="corr-7f21")
    args = parser.parse_args()
    try:
        validate(DATA["records"])
        levels, services, traces, _ = analyze(DATA["records"])
        print("DAY 110 |", DATA["title"])
        print(DATA["objective"])
        print("\nSeverity totals:", dict(levels))
        print("Events by service:", dict(services))
        selected = traces.get(args.correlation_id, [])
        print(f"\nCorrelation investigation: {args.correlation_id}")
        for row in selected:
            print(f"- {row['service']} | {row['severity']} | {row['detail']}")
        print("\nInvestigation result:",
              "ERROR PRESENT" if levels.get("ERROR", 0) + levels.get("FATAL", 0) else "NO ERRORS")
        print("\nPrivacy reminder: credentials and personal data must be redacted before ingestion.")
    except (KeyError, TypeError, ValueError) as exc:
        print("Log analysis error:", exc, file=sys.stderr)
        return 2
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
