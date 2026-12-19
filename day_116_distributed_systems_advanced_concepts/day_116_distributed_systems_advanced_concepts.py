#!/usr/bin/env python3
"""Day 116: Distributed Systems Advanced Concepts. Educational simulator with explicit input validation."""
import json, math, sys
DATA=json.loads(r'''{
    "day": 116,
    "slug": "distributed_systems_advanced_concepts",
    "title": "Distributed Systems Advanced Concepts",
    "mode": "consensus",
    "tools": "etcd, Redis Concepts",
    "objective": "Apply the CAP theorem carefully, calculate quorum requirements, and inspect a simplified leader-election result while distinguishing consensus from eventual convergence.",
    "concepts": [
        "CAP theorem under network partition",
        "majority quorum and voting",
        "leader election and terms",
        "consensus safety and liveness",
        "eventual consistency and anti-entropy",
        "split-brain prevention and fencing"
    ],
    "quorum": 3,
    "partition_present": true,
    "cap_policy": "CP",
    "term": 9,
    "replication_lag_seconds": 2,
    "records": [
        {
            "name": "node-1",
            "group": "cluster",
            "observed": 1,
            "threshold": 3,
            "status": "HEALTHY",
            "detail": "Healthy voter; current term 9; candidate vote granted.",
            "healthy": true,
            "vote_granted": true,
            "role": "LEADER",
            "term": 9
        },
        {
            "name": "node-2",
            "group": "cluster",
            "observed": 1,
            "threshold": 3,
            "status": "HEALTHY",
            "detail": "Healthy voter; current term 9; candidate vote granted.",
            "healthy": true,
            "vote_granted": true,
            "role": "FOLLOWER",
            "term": 9
        },
        {
            "name": "node-3",
            "group": "cluster",
            "observed": 1,
            "threshold": 3,
            "status": "HEALTHY",
            "detail": "Healthy voter; current term 9; candidate vote granted.",
            "healthy": true,
            "vote_granted": true,
            "role": "FOLLOWER",
            "term": 9
        },
        {
            "name": "node-4",
            "group": "cluster",
            "observed": 0,
            "threshold": 3,
            "status": "UNAVAILABLE",
            "detail": "Node is isolated by the network partition.",
            "healthy": false,
            "vote_granted": false,
            "role": "FOLLOWER",
            "term": 8
        },
        {
            "name": "node-5",
            "group": "cluster",
            "observed": 0,
            "threshold": 3,
            "status": "UNAVAILABLE",
            "detail": "Node is isolated by the network partition.",
            "healthy": false,
            "vote_granted": false,
            "role": "FOLLOWER",
            "term": 8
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
    healthy=[r for r in data["records"] if r["healthy"]]
    votes=sum(1 for r in healthy if r["vote_granted"])
    leaders=[r["name"] for r in healthy if r["role"]=="LEADER"]
    majority=len(data["records"])//2+1
    return {"cap_partition_present":data["partition_present"],
            "cap_policy_during_partition":data["cap_policy"],
            "healthy_voters":len(healthy),"votes_received":votes,
            "quorum_required":data["quorum"],"majority_required":majority,
            "quorum_reached":votes>=data["quorum"],
            "elected_leaders":leaders,"single_leader":len(leaders)==1,
            "term_values":sorted({r["term"] for r in data["records"]}),
            "replication_lag_seconds":data["replication_lag_seconds"]}
def main():
    try:
        validate(DATA)
        result=analyze(DATA)
        print("DAY 116 | Distributed Systems Advanced Concepts")
        print(DATA["objective"])
        print("-"*70)
        print(json.dumps(result,indent=2,sort_keys=True))
        print("\nEvidence:")
        for row in DATA["records"]: print(f'- {row["name"]} [{row["status"]}] {row["detail"]}')
    except (KeyError,TypeError,ValueError) as exc:
        print("Analysis error:",exc,file=sys.stderr); return 2
    return 0
if __name__=="__main__": raise SystemExit(main())
