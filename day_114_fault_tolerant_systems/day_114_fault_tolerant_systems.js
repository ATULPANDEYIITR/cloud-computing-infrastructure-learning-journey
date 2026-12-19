"use strict";
/** Day 114: Fault-Tolerant Systems. Deterministic sample data; no cluster is modified. */
const DATA={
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
};
function validate(d){
 const seen=new Set();
 for(const r of d.records){if(!r.name||seen.has(r.name))throw new Error("Record names must be unique.");seen.add(r.name);
  if(typeof r.observed!=="number"||!Number.isFinite(r.observed))throw new Error("Invalid observation.");}
}
function analyze(d){
 let consecutive=0,openedAt=null;
 for(const event of d.request_outcomes){if(event.success)consecutive=0;else{consecutive++;if(consecutive>=d.failure_threshold){openedAt=event.id;break;}}}
 const plan=Array.from({length:4},(_,i)=>({attempt:i+1,delay_ms:d.base_backoff_ms*2**i}));
 const admitted=Math.min(d.offered_requests,d.pool_capacity+d.queue_capacity);
 return {breaker_state_after_probe:openedAt?(d.half_open_probe_success?"CLOSED":"OPEN"):"CLOSED",
  breaker_opened_at:openedAt,retry_backoff_plan:plan,bulkhead_admitted:admitted,
  bulkhead_rejected:d.offered_requests-admitted,half_open_probe_succeeded:d.half_open_probe_success};
}
function main(){
 try{validate(DATA);console.log("DAY 114 | Fault-Tolerant Systems");console.log(DATA.objective);
  console.log("\nAnalysis:",JSON.stringify(analyze(DATA),null,2));
  console.log("\nEvidence:");for(const r of DATA.records)console.log("- "+r.name+" ["+r.status+"] "+r.detail);
 }catch(e){console.error("Analysis error:",e.message);process.exitCode=2;}
}
main();
