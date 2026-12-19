"use strict";
/** Day 120: Extreme Advanced Cloud Infrastructure Capstone. Educational scenario using local sample data only. */
const DATA={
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
};
function validate(d){const seen=new Set();for(const r of d.records){if(!r.name||seen.has(r.name))throw new Error("Record names must be unique.");seen.add(r.name);if(typeof r.observed!=="number"||!Number.isFinite(r.observed))throw new Error("Invalid observation.");}}
function analyze(d){const rows=d.records,weight=rows.reduce((a,r)=>a+r.weight,0),score=rows.reduce((a,r)=>a+r.score*r.weight,0)/weight;const weak=rows.filter(r=>r.score<r.threshold).map(r=>r.name),gaps=rows.filter(r=>r.required&&r.score<r.threshold).map(r=>r.name);const withinCost=d.monthly_cost<=d.cost_budget,availability=d.measured_availability>=d.availability_target;return {weighted_readiness_pct:Number(score.toFixed(2)),below_target_components:weak,required_gaps:gaps,monthly_cost:d.monthly_cost,cost_budget:d.cost_budget,within_cost_budget:withinCost,availability_pct:d.measured_availability,availability_target_pct:d.availability_target,availability_objective_met:availability,overall_gate:gaps.length===0&&availability&&withinCost?"READY FOR REVIEW":"REMEDIATION REQUIRED"};}
function main(){try{validate(DATA);const result=analyze(DATA);console.log("DAY 120 | Extreme Advanced Cloud Infrastructure Capstone");console.log(DATA.objective);console.log("-".repeat(76));console.log(JSON.stringify(result,null,2));console.log("\nSource evidence:");for(const r of DATA.records)console.log("- "+r.name+" ["+r.status+"] "+r.detail);}catch(e){console.error("Capstone analysis error:",e.message);process.exitCode=2;}}
main();
