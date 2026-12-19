# Day 110: Logging Infrastructure

## Learning objective
Design a structured logging workflow that aggregates events from distributed services, correlates related requests, supports severity-based investigation, and protects sensitive information.

**Tool focus:** ELK Stack Concepts

## Topics covered
1. structured JSON log records
2. severity and event taxonomy
3. centralized collection and indexing
4. correlation IDs across service boundaries
5. retention, redaction, and role-based access

## Structured logging and investigation
Structured logs encode fields such as timestamp, service, severity, correlation ID, message, and attributes in a predictable schema. A centralized collector can receive records from hosts and containers, parse them, enrich them with deployment metadata, and send them to a searchable index.

The sample contains a gateway request followed by an orders database retry and a payment-provider timeout. The three events share `corr-7f21`. Filtering on that correlation identifier reconstructs the request's operational story across service boundaries. A separate readiness event and consumer recovery event illustrate unrelated activity.

Logs explain individual events. Metrics describe aggregated behavior over time. Traces expose the path and timing of one request. These signals complement each other and should use consistent service names and trace context.

## Severity design
- **DEBUG:** detailed diagnostics, usually disabled or sampled in production.
- **INFO:** normal state transitions and business events.
- **WARN:** unexpected behavior that has not yet caused a confirmed failure.
- **ERROR:** an operation failed and requires investigation.
- **FATAL:** a process or critical subsystem cannot continue.

Severity definitions should be consistent across teams. Avoid using ERROR for every retry or expected client validation failure, because noisy logs make real incidents harder to find.

## Files and execution

| File | Purpose |
|---|---|
| `day_110_logging_infrastructure.py` | Validates log records and groups severity, services, and correlation IDs |
| `day_110_logging_infrastructure.js` | Node.js version using built-in collections |
| `day_110_logging_infrastructure.cpp` | C++17 severity and correlation analysis |
| `Day110Scenario.java` | Java 17 implementation |
| `day_110_logging_infrastructure.sql` | PostgreSQL schema, indexes, seed records, and investigation queries |

Python: `python day_110_logging_infrastructure.py`

Node.js: `node day_110_logging_infrastructure.js`

C++17: `g++ -std=c++17 -O2 -Wall -Wextra day_110_logging_infrastructure.cpp -o day110`, then run `./day110`.

Java 17: `javac Day110Scenario.java`, then `java Day110Scenario`.

PostgreSQL: `psql -U postgres -d learning_lab -f day_110_logging_infrastructure.sql`.

The Python, JavaScript, C++, and Java programs require no third-party packages. The SQL script is designed for PostgreSQL 13 or later.

## Centralized logging architecture
A typical ingestion path is: application or infrastructure process → logging agent or collector → transport or message buffer → parser and enrichment → index or object storage → dashboards and alerting. The collector should tolerate temporary outages and apply back-pressure rather than silently dropping critical events.

Define retention tiers. Recent operational logs may need fast search, while older records can move to lower-cost storage subject to policy. Protect the logging platform itself because log data can contain sensitive operational details.

## Privacy and security safeguards
Never write passwords, API keys, bearer tokens, private keys, payment card data, or unnecessary personal data to logs. Redact at source where possible. Restrict index access by role, encrypt data in transit and at rest, audit searches, and set a documented retention period. The sample includes a redaction marker rather than a real credential.

## Complexity and exercises
The sample aggregation is **O(n)** time for *n* log records, with **O(n)** space for correlation groups and counters. A real log platform's cost is driven by ingestion volume, retention, index structure, and the number of distinct indexed fields.

1. Add a fifth severity level only after defining its operational meaning.
2. Add a JSON attribute for deployment version and group errors by version.
3. Create a query that finds the most frequent error message in a one-hour window.
4. Add a test that rejects an event missing its correlation identifier.
5. Explain how you would prevent a high-cardinality field from overwhelming an index.

## Expected outcome
You should be able to define a structured log schema, correlate events across services, distinguish severity levels, write basic aggregation queries, and explain why log redaction and access controls are required.