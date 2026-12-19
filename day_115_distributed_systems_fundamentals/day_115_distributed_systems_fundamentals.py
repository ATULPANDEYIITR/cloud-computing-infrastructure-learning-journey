#!/usr/bin/env python3
"""Day 115: Distributed Systems Fundamentals. Educational simulator with explicit input validation."""
import json, math, sys
DATA=json.loads(r'''{
    "day": 115,
    "slug": "distributed_systems_fundamentals",
    "title": "Distributed Systems Fundamentals",
    "mode": "distributed",
    "tools": "Python, Distributed Systems Concepts",
    "objective": "Model a replicated service across nodes, reason about partitions and replica availability, and compare consistency, availability, and communication trade-offs.",
    "concepts": [
        "nodes, messages, and network delays",
        "replication and data copies",
        "strong and eventual consistency",
        "network partitions and partial failure",
        "quorum reads and writes",
        "idempotent operations and duplicate delivery"
    ],
    "quorum": 2,
    "records": [
        {
            "name": "replica-a",
            "group": "partition-0",
            "observed": 12,
            "threshold": 2,
            "status": "AVAILABLE",
            "detail": "Replica A is reachable and stores version 12.",
            "partition": "partition-0",
            "version": 12,
            "available": true
        },
        {
            "name": "replica-b",
            "group": "partition-0",
            "observed": 12,
            "threshold": 2,
            "status": "AVAILABLE",
            "detail": "Replica B is reachable and stores version 12.",
            "partition": "partition-0",
            "version": 12,
            "available": true
        },
        {
            "name": "replica-c",
            "group": "partition-0",
            "observed": 11,
            "threshold": 2,
            "status": "AVAILABLE",
            "detail": "Replica C is reachable but one version behind.",
            "partition": "partition-0",
            "version": 11,
            "available": true
        },
        {
            "name": "replica-d",
            "group": "partition-1",
            "observed": 8,
            "threshold": 2,
            "status": "AVAILABLE",
            "detail": "Replica D is reachable and stores version 8.",
            "partition": "partition-1",
            "version": 8,
            "available": true
        },
        {
            "name": "replica-e",
            "group": "partition-1",
            "observed": 8,
            "threshold": 2,
            "status": "UNAVAILABLE",
            "detail": "Replica E cannot be reached during the sample partition.",
            "partition": "partition-1",
            "version": 8,
            "available": false
        }
    ]
}''')
def validate(data):
    if not data.get("records"): raise ValueError("At least one evidence record is required.")
    names=set()
    for row in data["records"]:
        if not row.get("name") or row["name"] in names: raise ValueError("Names must be unique.")
        names.add(row["name"])
        if not math.isfinite(float(row["observed"])): raise ValueError("Observation must be finite.")
def analyze(data):
    partitions={}
    for row in data["records"]:
        item=partitions.setdefault(row["partition"],{"available":0,"versions":[],"members":0})
        item["members"]+=1
        if row["available"]: item["available"]+=1; item["versions"].append(row["version"])
    report={}
    for name,item in partitions.items():
        versions=item["versions"]
        report[name]={"members":item["members"],"available_replicas":item["available"],
                      "quorum":data["quorum"],"quorum_available":item["available"]>=data["quorum"],
                      "version_skew":max(versions)-min(versions) if versions else None}
    return {"partitions":report,"partition_policy":"Check read/write quorum before accepting a consistency-sensitive operation."}
def main():
    try:
        validate(DATA)
        result=analyze(DATA)
        print("DAY 115 | Distributed Systems Fundamentals")
        print(DATA["objective"])
        print("-"*70)
        print(json.dumps(result,indent=2,sort_keys=True))
        print("\nEvidence:")
        for row in DATA["records"]: print(f'- {row["name"]} [{row["status"]}] {row["detail"]}')
    except (KeyError,TypeError,ValueError) as exc:
        print("Analysis error:",exc,file=sys.stderr); return 2
    return 0
if __name__=="__main__": raise SystemExit(main())
