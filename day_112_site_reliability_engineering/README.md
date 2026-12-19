# Day 112: Site Reliability Engineering

## Learning objective
Use service-level indicators and objectives to measure reliability, calculate error budgets over a rolling window, and connect reliability evidence to incident and release decisions.

**Tools:** Prometheus, Grafana

## Topics covered
1. SLI, SLO, and SLA differences
2. availability and latency indicators
3. measurement windows and eligibility rules
4. error-budget calculations
5. burn rate and release risk
6. incident response and blameless reviews

## SLI, SLO, SLA, and error budget
An SLI is a measured outcome such as successful requests divided by eligible requests. An SLO is the internal target for that indicator over a defined window. An SLA is a customer-facing commitment that may include contractual consequences.

The program calculates availability as good requests / total requests × 100. Allowed bad events equal total requests × (1 - target / 100). Remaining error budget equals allowed bad events minus observed bad events. A negative balance means the sample window missed its objective. Checkout is intentionally below target to demonstrate an exhausted budget.

Use stable eligibility rules and consistent rolling windows. Burn rate describes how quickly the budget is being consumed relative to its expected rate. Error-budget policy can guide release risk, but it does not replace incident judgment or customer communication.

## Files
- `day_112_site_reliability_engineering.py`: Python simulation and validation.
- `day_112_site_reliability_engineering.js`: Node.js implementation.
- `day_112_site_reliability_engineering.cpp`: C++17 evidence analysis.
- `Day112Scenario.java`: Java 17 implementation.
- `day_112_site_reliability_engineering.sql`: PostgreSQL tables, indexes, sample data, and reports.

## Run
Python: `python day_112_site_reliability_engineering.py`

Node.js: `node day_112_site_reliability_engineering.js`

C++17: `g++ -std=c++17 -O2 -Wall -Wextra day_112_site_reliability_engineering.cpp -o day112`, then `./day112`.

Java 17: `javac Day112Scenario.java`, then `java Day112Scenario`.

PostgreSQL 13+: `psql -U postgres -d learning_lab -f day_112_site_reliability_engineering.sql`.

The four application programs use standard language libraries only. The dataset is deterministic and illustrative. The SQL file creates day-specific objects in the connected database.

## Design and validation notes
The applications reject duplicate or missing record names and non-finite measurements. The analysis output includes source evidence so that the result can be reviewed. The SQL schema uses primary keys, check constraints, indexes, and JSONB only where flexible attributes are useful. The simulation does not instrument live services, provision infrastructure, or make a failover change.

## Complexity
The sample analysis is O(n) time and O(n) auxiliary space for *n* records. Sorting spans or operational timelines costs O(n log n). Production scale depends on telemetry volume, retention, collection overhead, query concurrency, and sampling policy.

## Practical exercises
1. Add one additional service or infrastructure node and update the SQL seed data.
2. Introduce one missing reference or unhealthy component and confirm that the analysis detects it.
3. Change the threshold and explain how the operational decision changes.
4. Add tests for empty input, duplicate names, invalid numeric values, and missing relationships.
5. Write one paragraph describing a failure that the sample model does not capture.

## Expected learning outcome
You should be able to explain the relevant architecture, read the generated evidence, justify the calculated decision, and identify the extra controls required before adapting the model to production.

## Further reading
- [OpenTelemetry documentation](https://opentelemetry.io/docs/)
- [Jaeger documentation](https://www.jaegertracing.io/docs/)
- [Google SRE books](https://sre.google/books/)
- [AWS Well-Architected Framework](https://docs.aws.amazon.com/wellarchitected/latest/framework/welcome.html)