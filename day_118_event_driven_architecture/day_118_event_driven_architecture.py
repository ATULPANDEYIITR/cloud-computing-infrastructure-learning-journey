#!/usr/bin/env python3
"""Day 118: Event-Driven Architecture. Validated sample scenario; no real cloud resources are changed."""
import json,math,sys
DATA=json.loads(r'''{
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
}''')
def validate(data):
    seen=set()
    for row in data["records"]:
        if not row.get("name") or row["name"] in seen: raise ValueError("Names must be unique.")
        seen.add(row["name"])
        if not math.isfinite(float(row["observed"])): raise ValueError("Measurements must be finite.")
def analyze(data):
    rows=data["records"]
    delivered=sum(1 for r in rows if r["delivery_status"]=="DELIVERED")
    dead=sum(1 for r in rows if r["delivery_status"]=="DEAD_LETTER")
    retried=sum(1 for r in rows if r["attempts"]>1)
    return {"events":len(rows),"delivered":delivered,"retried":retried,
            "dead_letter":dead,"delivery_success_pct":round(100*delivered/len(rows),2),
            "dead_letter_ids":[r["name"] for r in rows if r["delivery_status"]=="DEAD_LETTER"]}
def main():
    try:
        validate(DATA); result=analyze(DATA)
        print("DAY 118 | Event-Driven Architecture");print(DATA["objective"]);print("-"*76)
        print(json.dumps(result,indent=2,sort_keys=True))
        print("\nSource evidence:")
        for row in DATA["records"]: print(f'- {row["name"]} [{row["status"]}] {row["detail"]}')
    except (KeyError,TypeError,ValueError) as exc:
        print("Capstone analysis error:",exc,file=sys.stderr);return 2
    return 0
if __name__=="__main__":raise SystemExit(main())
