"use strict";
/** Day 118: Event-Driven Architecture. Educational scenario using local sample data only. */
const DATA={
    "day": 118,
    "slug": "event_driven_architecture",
    "title": "Event-Driven Architecture",
    "mode": "events",
    "tools": "Apache Kafka, RabbitMQ",
    "objective": "Model event publication, topic-based routing, consumer acknowledgement, bounded retries, and dead-letter handling for asynchronous communication between cloud services.",
    "concepts": [
        "events and event producers",
        "topics, queues, and partitions",
        "consumer groups and offset management",
        "acknowledgement and delivery guarantees",
        "retry topics and dead-letter queues",
        "ordering, idempotency, and schema evolution"
    ],
    "records": [
        {
            "name": "order-created-1001",
            "group": "orders",
            "observed": 1,
            "threshold": 3,
            "status": "DELIVERED",
            "detail": "Consumer acknowledged the order-created event.",
            "topic": "orders.events",
            "attempts": 1,
            "max_attempts": 3,
            "delivery_status": "DELIVERED",
            "producer": "orders-service"
        },
        {
            "name": "payment-authorized-2001",
            "group": "payments",
            "observed": 2,
            "threshold": 3,
            "status": "RETRIED",
            "detail": "First delivery failed transiently; retry succeeded.",
            "topic": "payments.events",
            "attempts": 2,
            "max_attempts": 3,
            "delivery_status": "DELIVERED",
            "producer": "payments-service"
        },
        {
            "name": "shipment-requested-3001",
            "group": "shipping",
            "observed": 4,
            "threshold": 3,
            "status": "DEAD_LETTER",
            "detail": "Delivery exceeded retry policy and entered the dead-letter queue.",
            "topic": "shipping.events",
            "attempts": 4,
            "max_attempts": 3,
            "delivery_status": "DEAD_LETTER",
            "producer": "orders-service"
        },
        {
            "name": "inventory-adjusted-4001",
            "group": "inventory",
            "observed": 1,
            "threshold": 3,
            "status": "DELIVERED",
            "detail": "Inventory consumer acknowledged the event.",
            "topic": "inventory.events",
            "attempts": 1,
            "max_attempts": 3,
            "delivery_status": "DELIVERED",
            "producer": "inventory-service"
        },
        {
            "name": "invoice-generated-5001",
            "group": "billing",
            "observed": 1,
            "threshold": 3,
            "status": "DELIVERED",
            "detail": "Billing consumer completed processing and acknowledged.",
            "topic": "billing.events",
            "attempts": 1,
            "max_attempts": 3,
            "delivery_status": "DELIVERED",
            "producer": "billing-service"
        }
    ]
};
function validate(d){const seen=new Set();for(const r of d.records){if(!r.name||seen.has(r.name))throw new Error("Record names must be unique.");seen.add(r.name);if(typeof r.observed!=="number"||!Number.isFinite(r.observed))throw new Error("Invalid observation.");}}
function analyze(d){const rows=d.records,delivered=rows.filter(r=>r.delivery_status==="DELIVERED").length,dead=rows.filter(r=>r.delivery_status==="DEAD_LETTER").length,retried=rows.filter(r=>r.attempts>1).length;return {events:rows.length,delivered,retried,dead_letter:dead,delivery_success_pct:Number((100*delivered/rows.length).toFixed(2)),dead_letter_ids:rows.filter(r=>r.delivery_status==="DEAD_LETTER").map(r=>r.name)};}
function main(){try{validate(DATA);const result=analyze(DATA);console.log("DAY 118 | Event-Driven Architecture");console.log(DATA.objective);console.log("-".repeat(76));console.log(JSON.stringify(result,null,2));console.log("\nSource evidence:");for(const r of DATA.records)console.log("- "+r.name+" ["+r.status+"] "+r.detail);}catch(e){console.error("Capstone analysis error:",e.message);process.exitCode=2;}}
main();
