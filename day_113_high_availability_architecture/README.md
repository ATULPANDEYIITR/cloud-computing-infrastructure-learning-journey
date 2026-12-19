# Day 113: High Availability Architecture

## Learning objective
Model a multi-zone application with redundant nodes, compare healthy capacity against demand, and demonstrate why spreading workloads across independent failure zones reduces single points of failure.

**Tools:** AWS Architecture Concepts

## Topics covered
1. availability and failure domains
2. multi-zone redundancy
3. health checks and traffic routing
4. capacity headroom and N+1 design
5. replication and failover
6. recovery testing and dependency risk

## Multi-zone high availability model
High availability reduces the impact of a component or zone failure through redundancy and controlled failover. The example distributes four API nodes across three zones. One node is unavailable and contributes no usable capacity. The analyzer adds capacity only for healthy nodes and compares it with the illustrative demand.

Capacity headroom matters. A design that can serve normal demand but fails after losing one zone is not genuinely resilient. Plan for N+1 or zone-loss capacity where required, test health checks, avoid shared dependencies that recreate a single point of failure, and test restoration rather than relying only on architecture diagrams.

## Files
- `day_113_high_availability_architecture.py`: Python simulation and validation.
- `day_113_high_availability_architecture.js`: Node.js implementation.
- `day_113_high_availability_architecture.cpp`: C++17 evidence analysis.
- `Day113Scenario.java`: Java 17 implementation.
- `day_113_high_availability_architecture.sql`: PostgreSQL tables, indexes, sample data, and reports.

## Run
Python: `python day_113_high_availability_architecture.py`

Node.js: `node day_113_high_availability_architecture.js`

C++17: `g++ -std=c++17 -O2 -Wall -Wextra day_113_high_availability_architecture.cpp -o day113`, then `./day113`.

Java 17: `javac Day113Scenario.java`, then `java Day113Scenario`.

PostgreSQL 13+: `psql -U postgres -d learning_lab -f day_113_high_availability_architecture.sql`.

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