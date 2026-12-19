#!/usr/bin/env python3
"""Day 114: Fault-Tolerant Systems. Educational simulator with explicit input validation."""
import json, math, sys
DATA=json.loads(r'''{
    "day": 114,
    "slug": "fault_tolerant_systems",
    "title": "Fault-Tolerant Systems",
    "mode": "fault",
    "tools": "Resilience Patterns",
    "objective": "Evaluate retry policies, exponential backoff, circuit breakers, and bulkheads so that transient failures do not cascade into a larger service outage.",
    "concepts": [
        "failure detection and failure domains",
        "bounded retries and exponential backoff",
        "circuit breaker closed, open, and half-open states",
        "bulkhead isolation and concurrency limits",
        "timeouts and graceful degradation",
        "idempotency and retry safety"
    ],
    "failure_threshold": 3,
    "base_backoff_ms": 100,
    "pool_capacity": 4,
    "queue_capacity": 2,
    "offered_requests": 7,
    "request_outcomes": [
        {
            "id": "req-1",
            "success": true
        },
        {
            "id": "req-2",
            "success": false
        },
        {
            "id": "req-3",
            "success": false
        },
        {
            "id": "req-4",
            "success": false
        },
        {
            "id": "req-5",
            "success": true
        }
    ],
    "half_open_probe_success": true,
    "records": [
        {
            "name": "payment-provider",
            "group": "external-dependency",
            "observed": 3,
            "threshold": 3,
            "status": "WARNING",
            "detail": "Three consecutive failed calls open the circuit breaker.",
            "observed_attempts": 3
        },
        {
            "name": "email-provider",
            "group": "external-dependency",
            "observed": 1,
            "threshold": 3,
            "status": "PASS",
            "detail": "One transient failure is recovered within the bounded retry policy.",
            "observed_attempts": 2
        },
        {
            "name": "worker-pool",
            "group": "bulkhead",
            "observed": 7,
            "threshold": 6,
            "status": "WARNING",
            "detail": "Seven requests arrive while the pool and queue can admit six.",
            "observed_attempts": 7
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
    threshold=data["failure_threshold"]
    consecutive=0
    opened=False
    opened_at=None
    for event in data["request_outcomes"]:
        if event["success"]:
            consecutive=0
        else:
            consecutive+=1
            if consecutive>=threshold:
                opened=True
                opened_at=event["id"]
                break
    probe=data["half_open_probe_success"]
    final_state="CLOSED" if opened and probe else "OPEN" if opened else "CLOSED"
    retry_plan=[]
    for attempt in range(1,5):
        delay=data["base_backoff_ms"]*(2**(attempt-1))
        retry_plan.append({"attempt":attempt,"delay_ms":delay})
    admitted=min(data["offered_requests"],data["pool_capacity"]+data["queue_capacity"])
    return {"breaker_state_after_probe":final_state,"breaker_opened_at":opened_at,
            "retry_backoff_plan":retry_plan,"bulkhead_admitted":admitted,
            "bulkhead_rejected":data["offered_requests"]-admitted,
            "half_open_probe_succeeded":probe}
def main():
    try:
        validate(DATA)
        result=analyze(DATA)
        print("DAY 114 | Fault-Tolerant Systems")
        print(DATA["objective"])
        print("-"*70)
        print(json.dumps(result,indent=2,sort_keys=True))
        print("\nEvidence:")
        for row in DATA["records"]: print(f'- {row["name"]} [{row["status"]}] {row["detail"]}')
    except (KeyError,TypeError,ValueError) as exc:
        print("Analysis error:",exc,file=sys.stderr); return 2
    return 0
if __name__=="__main__": raise SystemExit(main())
