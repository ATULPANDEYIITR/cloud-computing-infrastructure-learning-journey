#!/usr/bin/env python3
"""Day 120: Extreme Advanced Cloud Infrastructure Capstone. Validated sample scenario; no real cloud resources are changed."""
import json,math,sys
DATA=json.loads(r'''{
    "day": 120,
    "slug": "extreme_advanced_cloud_infrastructure_capstone",
    "title": "Extreme Advanced Cloud Infrastructure Capstone",
    "mode": "capstone",
    "tools": "AWS, Kubernetes, Terraform, Ansible, Docker, GitHub Actions, Prometheus, Grafana",
    "objective": "Design and assess an enterprise-grade cloud platform that combines secure multi-region infrastructure, Kubernetes, infrastructure as code, CI/CD, distributed services, event processing, observability, high availability, disaster recovery, and FinOps governance.",
    "concepts": [
        "multi-region and hybrid/multi-cloud topology",
        "Kubernetes platform and microservices",
        "Terraform modules and Ansible configuration",
        "secure CI/CD and artifact provenance",
        "observability with metrics, logs, and traces",
        "SLOs, error budgets, and incident response",
        "event streaming and distributed data",
        "backup, failover, RPO, and RTO",
        "cost allocation and continuous optimization"
    ],
    "monthly_cost": 17800,
    "cost_budget": 20000,
    "availability_target": 99.95,
    "measured_availability": 99.96,
    "records": [
        {
            "name": "network-foundation",
            "group": "platform",
            "observed": 98,
            "threshold": 90,
            "status": "PASS",
            "detail": "Private networking, segmentation, and controlled ingress are defined.",
            "score": 98,
            "weight": 0.12,
            "required": true
        },
        {
            "name": "compute-and-kubernetes",
            "group": "platform",
            "observed": 92,
            "threshold": 85,
            "status": "PASS",
            "detail": "Kubernetes nodes are distributed across failure zones with capacity headroom.",
            "score": 92,
            "weight": 0.14,
            "required": true
        },
        {
            "name": "storage-and-data",
            "group": "data",
            "observed": 88,
            "threshold": 85,
            "status": "PASS",
            "detail": "Encrypted storage, database replication, backup, and restore procedures are documented.",
            "score": 88,
            "weight": 0.12,
            "required": true
        },
        {
            "name": "infrastructure-as-code",
            "group": "automation",
            "observed": 94,
            "threshold": 85,
            "status": "PASS",
            "detail": "Terraform modules and Ansible configuration are versioned and repeatable.",
            "score": 94,
            "weight": 0.1,
            "required": true
        },
        {
            "name": "ci-cd-and-supply-chain",
            "group": "delivery",
            "observed": 90,
            "threshold": 85,
            "status": "PASS",
            "detail": "Build, tests, image scan, signing, and environment gates are represented.",
            "score": 90,
            "weight": 0.1,
            "required": true
        },
        {
            "name": "identity-and-security",
            "group": "security",
            "observed": 86,
            "threshold": 90,
            "status": "WARNING",
            "detail": "Least privilege and encryption are present; key rotation evidence needs improvement.",
            "score": 86,
            "weight": 0.12,
            "required": true
        },
        {
            "name": "observability-and-sre",
            "group": "operations",
            "observed": 84,
            "threshold": 80,
            "status": "PASS",
            "detail": "Metrics, logs, traces, alert routes, and SLO dashboards are connected.",
            "score": 84,
            "weight": 0.1,
            "required": true
        },
        {
            "name": "disaster-recovery",
            "group": "resilience",
            "observed": 76,
            "threshold": 85,
            "status": "WARNING",
            "detail": "Backups exist; multi-region recovery exercise evidence is below target.",
            "score": 76,
            "weight": 0.1,
            "required": true
        },
        {
            "name": "finops-governance",
            "group": "governance",
            "observed": 91,
            "threshold": 80,
            "status": "PASS",
            "detail": "Budgets, owner tags, allocation, and rightsizing reviews are defined.",
            "score": 91,
            "weight": 0.1,
            "required": true
        }
    ]
}''')
def validate(data):
    seen=set()
    for row in data["records"]:
        if not row.get("name") or row["name"] in seen: raise ValueError("Names must be unique.")
        seen.add(row["name"])
        if not math.isfinite(float(row["observed"])): raise ValueError("Measurements must be finite.")
def analyze(data):
    rows=data["records"]; weight=sum(r["weight"] for r in rows)
    score=sum(r["score"]*r["weight"] for r in rows)/weight
    weak=[r["name"] for r in rows if r["score"]<r["threshold"]]
    required_gaps=[r["name"] for r in rows if r["required"] and r["score"]<r["threshold"]]
    return {"weighted_readiness_pct":round(score,2),"below_target_components":weak,
            "required_gaps":required_gaps,"monthly_cost":data["monthly_cost"],
            "cost_budget":data["cost_budget"],"within_cost_budget":data["monthly_cost"]<=data["cost_budget"],
            "availability_pct":data["measured_availability"],
            "availability_target_pct":data["availability_target"],
            "availability_objective_met":data["measured_availability"]>=data["availability_target"],
            "overall_gate":"READY FOR REVIEW" if not required_gaps and data["measured_availability"]>=data["availability_target"] and data["monthly_cost"]<=data["cost_budget"] else "REMEDIATION REQUIRED"}
def main():
    try:
        validate(DATA); result=analyze(DATA)
        print("DAY 120 | Extreme Advanced Cloud Infrastructure Capstone");print(DATA["objective"]);print("-"*76)
        print(json.dumps(result,indent=2,sort_keys=True))
        print("\nSource evidence:")
        for row in DATA["records"]: print(f'- {row["name"]} [{row["status"]}] {row["detail"]}')
    except (KeyError,TypeError,ValueError) as exc:
        print("Capstone analysis error:",exc,file=sys.stderr);return 2
    return 0
if __name__=="__main__":raise SystemExit(main())
