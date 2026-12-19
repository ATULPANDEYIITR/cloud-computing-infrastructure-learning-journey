#!/usr/bin/env python3
"""Day 119: Hybrid, Multi-Cloud and FinOps. Validated sample scenario; no real cloud resources are changed."""
import json,math,sys
DATA=json.loads(r'''{
    "day": 119,
    "slug": "hybrid_multi_cloud_and_finops",
    "title": "Hybrid, Multi-Cloud and FinOps",
    "mode": "finops",
    "tools": "AWS, Azure, Google Cloud, Cloud Cost Tools",
    "objective": "Compare cloud and private-infrastructure resource costs, inspect utilization and mandatory tagging, and estimate rightsizing opportunities without confusing cost optimization with reliability reduction.",
    "concepts": [
        "hybrid and multi-cloud placement",
        "provider portability and workload constraints",
        "resource tagging and cost allocation",
        "monthly cost, budgets, and forecasts",
        "utilization-based rightsizing",
        "FinOps collaboration and governance"
    ],
    "monthly_budget": 5000,
    "utilization_threshold": 20,
    "savings_rate": 0.3,
    "records": [
        {
            "name": "aws-compute-prod",
            "group": "AWS",
            "observed": 1450,
            "threshold": 5000,
            "status": "TAGGED",
            "detail": "Production compute; utilization 68 percent; owner and cost-centre tags present.",
            "provider": "AWS",
            "service": "compute",
            "environment": "production",
            "monthly_cost": 1450,
            "utilization_pct": 68,
            "tagged": true
        },
        {
            "name": "azure-database-prod",
            "group": "Azure",
            "observed": 980,
            "threshold": 5000,
            "status": "TAGGED",
            "detail": "Managed database; utilization 42 percent; backup policy retained.",
            "provider": "Azure",
            "service": "database",
            "environment": "production",
            "monthly_cost": 980,
            "utilization_pct": 42,
            "tagged": true
        },
        {
            "name": "gcp-analytics-dev",
            "group": "GCP",
            "observed": 620,
            "threshold": 5000,
            "status": "UNTAGGED",
            "detail": "Development analytics resource; utilization 12 percent; owner tag missing.",
            "provider": "GCP",
            "service": "analytics",
            "environment": "development",
            "monthly_cost": 620,
            "utilization_pct": 12,
            "tagged": false
        },
        {
            "name": "private-storage",
            "group": "Private",
            "observed": 760,
            "threshold": 5000,
            "status": "TAGGED",
            "detail": "Private storage allocation; utilization 35 percent; shared service cost allocated.",
            "provider": "Private",
            "service": "storage",
            "environment": "shared",
            "monthly_cost": 760,
            "utilization_pct": 35,
            "tagged": true
        },
        {
            "name": "aws-test-cluster",
            "group": "AWS",
            "observed": 420,
            "threshold": 5000,
            "status": "TAGGED",
            "detail": "Test cluster; utilization 8 percent; candidate for scheduled shutdown.",
            "provider": "AWS",
            "service": "kubernetes",
            "environment": "testing",
            "monthly_cost": 420,
            "utilization_pct": 8,
            "tagged": true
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
    providers={}; untagged=[]; saving=0.0
    for r in data["records"]:
        providers[r["provider"]]=providers.get(r["provider"],0)+r["monthly_cost"]
        if not r["tagged"]: untagged.append(r["name"])
        if r["utilization_pct"]<data["utilization_threshold"]:
            saving+=r["monthly_cost"]*data["savings_rate"]
    total=sum(providers.values())
    return {"monthly_spend":round(total,2),"budget":data["monthly_budget"],
            "budget_remaining":round(data["monthly_budget"]-total,2),
            "within_budget":total<=data["monthly_budget"],
            "provider_totals":providers,"untagged_resources":untagged,
            "estimated_rightsizing_savings":round(saving,2)}
def main():
    try:
        validate(DATA); result=analyze(DATA)
        print("DAY 119 | Hybrid, Multi-Cloud and FinOps");print(DATA["objective"]);print("-"*76)
        print(json.dumps(result,indent=2,sort_keys=True))
        print("\nSource evidence:")
        for row in DATA["records"]: print(f'- {row["name"]} [{row["status"]}] {row["detail"]}')
    except (KeyError,TypeError,ValueError) as exc:
        print("Capstone analysis error:",exc,file=sys.stderr);return 2
    return 0
if __name__=="__main__":raise SystemExit(main())
