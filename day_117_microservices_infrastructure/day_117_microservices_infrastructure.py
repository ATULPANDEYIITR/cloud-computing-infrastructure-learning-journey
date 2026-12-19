#!/usr/bin/env python3
"""Day 117: Microservices Infrastructure. Validated sample scenario; no real cloud resources are changed."""
import json,math,sys
DATA=json.loads(r'''{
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
}''')
def validate(data):
    seen=set()
    for row in data["records"]:
        if not row.get("name") or row["name"] in seen: raise ValueError("Names must be unique.")
        seen.add(row["name"])
        if not math.isfinite(float(row["observed"])): raise ValueError("Measurements must be finite.")
def analyze(data):
    report=[]
    for r in data["records"]:
        healthy=r["healthy_instances"]; minimum=r["minimum_instances"]
        report.append({"service":r["service"],"route":r["route"],"healthy":healthy,
                       "minimum":minimum,"route_ready":healthy>=minimum,
                       "version":r["version"]})
    return {"services":report,"routes_ready":all(x["route_ready"] for x in report),
            "degraded_services":[x["service"] for x in report if not x["route_ready"]]}
def main():
    try:
        validate(DATA); result=analyze(DATA)
        print("DAY 117 | Microservices Infrastructure");print(DATA["objective"]);print("-"*76)
        print(json.dumps(result,indent=2,sort_keys=True))
        print("\nSource evidence:")
        for row in DATA["records"]: print(f'- {row["name"]} [{row["status"]}] {row["detail"]}')
    except (KeyError,TypeError,ValueError) as exc:
        print("Capstone analysis error:",exc,file=sys.stderr);return 2
    return 0
if __name__=="__main__":raise SystemExit(main())
