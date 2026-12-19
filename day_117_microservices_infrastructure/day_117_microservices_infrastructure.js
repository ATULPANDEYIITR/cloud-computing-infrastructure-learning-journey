"use strict";
/** Day 117: Microservices Infrastructure. Educational scenario using local sample data only. */
const DATA={
    "day": 117,
    "slug": "microservices_infrastructure",
    "title": "Microservices Infrastructure",
    "mode": "microservices",
    "tools": "Kubernetes, Nginx",
    "objective": "Model a service registry and API-gateway routing layer, verify that service instances meet minimum healthy capacity, and understand the infrastructure controls required for independent microservice deployment.",
    "concepts": [
        "service boundaries and independent deployment",
        "service discovery and health registration",
        "API gateway routing and path ownership",
        "east-west service communication",
        "configuration and secret delivery",
        "timeouts, retries, and observability"
    ],
    "records": [
        {
            "name": "orders-service",
            "group": "business-service",
            "observed": 2,
            "threshold": 2,
            "status": "HEALTHY",
            "detail": "Two healthy replicas registered for the orders route.",
            "service": "orders-service",
            "route": "/orders",
            "healthy_instances": 2,
            "minimum_instances": 2,
            "version": "2.4.1"
        },
        {
            "name": "payments-service",
            "group": "business-service",
            "observed": 1,
            "threshold": 2,
            "status": "DEGRADED",
            "detail": "Only one of two required payment replicas is healthy.",
            "service": "payments-service",
            "route": "/payments",
            "healthy_instances": 1,
            "minimum_instances": 2,
            "version": "3.1.0"
        },
        {
            "name": "inventory-service",
            "group": "business-service",
            "observed": 3,
            "threshold": 2,
            "status": "HEALTHY",
            "detail": "Three healthy replicas registered for inventory.",
            "service": "inventory-service",
            "route": "/inventory",
            "healthy_instances": 3,
            "minimum_instances": 2,
            "version": "1.8.2"
        },
        {
            "name": "identity-service",
            "group": "platform-service",
            "observed": 2,
            "threshold": 2,
            "status": "HEALTHY",
            "detail": "Identity endpoint has sufficient healthy replicas.",
            "service": "identity-service",
            "route": "/identity",
            "healthy_instances": 2,
            "minimum_instances": 2,
            "version": "2.0.0"
        }
    ]
};
function validate(d){const seen=new Set();for(const r of d.records){if(!r.name||seen.has(r.name))throw new Error("Record names must be unique.");seen.add(r.name);if(typeof r.observed!=="number"||!Number.isFinite(r.observed))throw new Error("Invalid observation.");}}
function analyze(d){const services=d.records.map(r=>({service:r.service,route:r.route,healthy:r.healthy_instances,minimum:r.minimum_instances,route_ready:r.healthy_instances>=r.minimum_instances,version:r.version}));return {services,routes_ready:services.every(x=>x.route_ready),degraded_services:services.filter(x=>!x.route_ready).map(x=>x.service)};}
function main(){try{validate(DATA);const result=analyze(DATA);console.log("DAY 117 | Microservices Infrastructure");console.log(DATA.objective);console.log("-".repeat(76));console.log(JSON.stringify(result,null,2));console.log("\nSource evidence:");for(const r of DATA.records)console.log("- "+r.name+" ["+r.status+"] "+r.detail);}catch(e){console.error("Capstone analysis error:",e.message);process.exitCode=2;}}
main();
