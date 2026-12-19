# Day 117: Microservices Infrastructure

## Learning objective
Model a service registry and API-gateway routing layer, verify that service instances meet minimum healthy capacity, and understand the infrastructure controls required for independent microservice deployment.

**Tools:** Kubernetes, Nginx

## Topics covered
1. service boundaries and independent deployment
2. service discovery and health registration
3. API gateway routing and path ownership
4. east-west service communication
5. configuration and secret delivery
6. timeouts, retries, and observability

## Service discovery and gateway routing
Each service registers one or more network endpoints together with a version, route prefix, zone, and health state. The gateway maps an incoming path to a logical service and forwards traffic only to endpoints considered healthy. The sample shows the payments service below its minimum replica count. A route can remain configured while the service is marked degraded; this distinction helps separate routing configuration from runtime readiness.

A production platform also needs authentication, authorization, request limits, deadlines, retries with idempotency, load balancing, service-to-service encryption, configuration ownership, and consistent telemetry. Kubernetes Services and DNS can provide discovery inside a cluster; an API gateway handles north-south policy and routing.

## Files
- `day_117_microservices_infrastructure.py`: Python implementation with validation and domain-specific analysis.
- `day_117_microservices_infrastructure.js`: Node.js implementation using built-in language features.
- `day_117_microservices_infrastructure.cpp`: C++17 sample-data analysis.
- `Day117Scenario.java`: Java 17 sample-data analysis.
- `day_117_microservices_infrastructure.sql`: PostgreSQL schema, constraints, indexes, sample records, and reporting queries.

## Execution
Python 3.10+: `python day_117_microservices_infrastructure.py`

Node.js 18+: `node day_117_microservices_infrastructure.js`

C++17: `g++ -std=c++17 -O2 -Wall -Wextra day_117_microservices_infrastructure.cpp -o day117`, then `./day117`.

Java 17: `javac Day117Scenario.java`, then `java Day117Scenario`.

PostgreSQL 13+: `psql -U postgres -d learning_lab -f day_117_microservices_infrastructure.sql`.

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