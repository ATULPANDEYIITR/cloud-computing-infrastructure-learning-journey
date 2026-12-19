# Day 118: Event-Driven Architecture

## Learning objective
Model event publication, topic-based routing, consumer acknowledgement, bounded retries, and dead-letter handling for asynchronous communication between cloud services.

**Tools:** Apache Kafka, RabbitMQ

## Topics covered
1. events and event producers
2. topics, queues, and partitions
3. consumer groups and offset management
4. acknowledgement and delivery guarantees
5. retry topics and dead-letter queues
6. ordering, idempotency, and schema evolution

## Event flow and delivery guarantees
An event records a fact that has already happened. Producers publish named events to a topic or queue; consumers process them independently. Acknowledgement tells the broker that the consumer has completed the work according to the selected delivery model. A retry handles transient failure. A dead-letter queue retains events that cannot be processed within the defined policy.

The example includes a shipment event that exceeds its retry limit and is routed to a dead-letter queue. This should trigger an alert and an operator workflow, not silent deletion. Consumers should be idempotent because at-least-once delivery can produce duplicates. Partition keys influence ordering and parallelism. Schema compatibility should be managed when events evolve.

## Files
- `day_118_event_driven_architecture.py`: Python implementation with validation and domain-specific analysis.
- `day_118_event_driven_architecture.js`: Node.js implementation using built-in language features.
- `day_118_event_driven_architecture.cpp`: C++17 sample-data analysis.
- `Day118Scenario.java`: Java 17 sample-data analysis.
- `day_118_event_driven_architecture.sql`: PostgreSQL schema, constraints, indexes, sample records, and reporting queries.

## Execution
Python 3.10+: `python day_118_event_driven_architecture.py`

Node.js 18+: `node day_118_event_driven_architecture.js`

C++17: `g++ -std=c++17 -O2 -Wall -Wextra day_118_event_driven_architecture.cpp -o day118`, then `./day118`.

Java 17: `javac Day118Scenario.java`, then `java Day118Scenario`.

PostgreSQL 13+: `psql -U postgres -d learning_lab -f day_118_event_driven_architecture.sql`.

The Python, JavaScript, C++, and Java programs are local simulations and do not require cloud credentials. Review SQL statements before executing them in a shared database.

## Architecture controls and limitations
The applications validate identifiers and numeric inputs before producing summaries. The SQL schema constrains state values and resource measurements. The sample values are intentionally small and deterministic. They do not provision resources, make real API calls, transfer production data, publish messages, or alter live routing.

A production design must add access control, secret management, encryption, audit logs, tested backups, monitoring, incident ownership, change control, and cost guardrails. A capstone readiness score is not proof of compliance or a guarantee of availability.

## Complexity
The program-level summaries are O(n) for *n* records and use O(n) space for grouping and result structures. A production system has additional complexity from service discovery, network calls, message ordering, concurrent consumers, distributed state, telemetry retention, and cloud billing granularity.

## Practical exercises
1. Change a replica count or consumer delivery state and recalculate the readiness result.
2. Add a new provider or platform component and preserve the same validation rules.
3. Add a failure scenario and document how the architecture contains it.
4. Compare the language output with the PostgreSQL report.
5. Propose three tests that would be required before a production deployment.

## Expected learning outcome
You should be able to explain the architecture, inspect the sample evidence, interpret the calculated result, and identify the engineering controls needed to turn the educational model into a production implementation.

## Further reading
- [Kubernetes documentation](https://kubernetes.io/docs/)
- [Terraform documentation](https://developer.hashicorp.com/terraform/docs)
- [OpenTelemetry documentation](https://opentelemetry.io/docs/)
- [Apache Kafka documentation](https://kafka.apache.org/documentation/)
- [AWS Well-Architected Framework](https://docs.aws.amazon.com/wellarchitected/latest/framework/welcome.html)
- [FinOps Foundation](https://www.finops.org/introduction/what-is-finops/)