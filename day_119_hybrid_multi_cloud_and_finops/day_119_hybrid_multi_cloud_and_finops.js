"use strict";
/** Day 119: Hybrid, Multi-Cloud and FinOps. Educational scenario using local sample data only. */
const DATA={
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
};
function validate(d){const seen=new Set();for(const r of d.records){if(!r.name||seen.has(r.name))throw new Error("Record names must be unique.");seen.add(r.name);if(typeof r.observed!=="number"||!Number.isFinite(r.observed))throw new Error("Invalid observation.");}}
function analyze(d){const providers={},untagged=[];let saving=0;for(const r of d.records){providers[r.provider]=(providers[r.provider]||0)+r.monthly_cost;if(!r.tagged)untagged.push(r.name);if(r.utilization_pct<d.utilization_threshold)saving+=r.monthly_cost*d.savings_rate;}const total=Object.values(providers).reduce((a,b)=>a+b,0);return {monthly_spend:Number(total.toFixed(2)),budget:d.monthly_budget,budget_remaining:Number((d.monthly_budget-total).toFixed(2)),within_budget:total<=d.monthly_budget,provider_totals:providers,untagged_resources:untagged,estimated_rightsizing_savings:Number(saving.toFixed(2))};}
function main(){try{validate(DATA);const result=analyze(DATA);console.log("DAY 119 | Hybrid, Multi-Cloud and FinOps");console.log(DATA.objective);console.log("-".repeat(76));console.log(JSON.stringify(result,null,2));console.log("\nSource evidence:");for(const r of DATA.records)console.log("- "+r.name+" ["+r.status+"] "+r.detail);}catch(e){console.error("Capstone analysis error:",e.message);process.exitCode=2;}}
main();
