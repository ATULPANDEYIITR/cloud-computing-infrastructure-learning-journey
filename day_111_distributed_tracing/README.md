# Day 111: Distributed Tracing

## Learning objective
Represent one request as a trace of related spans, validate parent-child context, and identify the slow service operation that contributes most to end-to-end latency.

**Tools:** OpenTelemetry, Jaeger

## Topics covered
1. trace IDs and span IDs
2. parent-child span relationships
3. context propagation across HTTP and messaging
4. span attributes and events
5. service dependency graphs
6. latency decomposition and sampling

## Trace model and analysis
A trace represents one request across service boundaries. Each span has a trace ID, span ID, optional parent span ID, service name, operation, duration, and status. The sample request begins at the API gateway and calls orders, inventory, payments, and Redis. Parent references form a dependency tree. The analyzer checks that every non-root parent exists and lists spans whose duration exceeds the local threshold.

The root span duration is not the sum of child durations. Parallel child operations can overlap. Use timestamps and parent-child relationships to identify the critical path. OpenTelemetry provides instrumentation APIs and context propagation; Jaeger visualizes trace data. Sampling should preserve a useful share of errors and slow traces.

## Files
- `day_111_distributed_tracing.py`: Python simulation and validation.
- `day_111_distributed_tracing.js`: Node.js implementation.
- `day_111_distributed_tracing.cpp`: C++17 evidence analysis.
- `Day111Scenario.java`: Java 17 implementation.
- `day_111_distributed_tracing.sql`: PostgreSQL tables, indexes, sample data, and reports.

## Run
Python: `python day_111_distributed_tracing.py`

Node.js: `node day_111_distributed_tracing.js`

C++17: `g++ -std=c++17 -O2 -Wall -Wextra day_111_distributed_tracing.cpp -o day111`, then `./day111`.

Java 17: `javac Day111Scenario.java`, then `java Day111Scenario`.

PostgreSQL 13+: `psql -U postgres -d learning_lab -f day_111_distributed_tracing.sql`.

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