# Day 109: Monitoring Fundamentals

## Learning objective
Collect infrastructure and application measurements, compare them with warning and critical thresholds, and turn raw telemetry into actionable health signals.

**Tools and concepts:** Prometheus

## Topics covered
1. metrics, labels, and time series
2. scrape and collection intervals
3. CPU, memory, disk, latency, and error-rate indicators
4. warning versus critical thresholds
5. availability indicators
6. alert fatigue and actionable alerts

## Scenario and architecture
This day uses a small, deterministic cloud-operations scenario. The sample records represent the kind of evidence an infrastructure team would collect while operating a real service. The program implementations validate the input, calculate a topic-relevant summary, and print the underlying records so that the decision can be inspected rather than accepted as a black box.

## Metric interpretation
A metric is a named measurement observed over time. CPU utilization, memory usage, disk occupancy, request latency, error rate, and availability describe different parts of system health. Units and labels are part of the metric contract. Keep label cardinality bounded; do not attach user IDs or request IDs as Prometheus labels.

The implementation uses direction-aware thresholds. For lower-is-better measurements, values above warning and critical limits are degraded. For higher-is-better measurements such as availability, values below the corresponding limits are degraded. A monitoring system should also consider duration, rate of change, baseline, and service impact rather than alerting on every isolated sample.

## Files
- `day_109_monitoring_fundamentals.py`: Python implementation with input checks and a readable analysis report.
- `day_109_monitoring_fundamentals.js`: JavaScript implementation using Node.js built-ins only.
- `day_109_monitoring_fundamentals.cpp`: C++17 implementation using the standard library.
- `Day109Scenario.java`: Java 17 implementation using records and collections.
- `day_109_monitoring_fundamentals.sql`: PostgreSQL schema, representative rows, indexes, views, and analysis queries.

## Run the implementations

### Python 3.10+
```bash
python day_109_monitoring_fundamentals.py
python day_109_monitoring_fundamentals.py --strict
```
No third-party Python packages are required.

### Node.js 18+
```bash
node day_109_monitoring_fundamentals.js
node day_109_monitoring_fundamentals.js --strict
```

### C++17
```bash
g++ -std=c++17 -O2 -Wall -Wextra day_109_monitoring_fundamentals.cpp -o day109
./day109
```
On Windows PowerShell, run `.\day109.exe` after compiling with a Windows C++ compiler.

### Java 17
```bash
javac Day109Scenario.java
java Day109Scenario
```

### PostgreSQL 13+
Connect to a development database and execute:
```bash
psql -U postgres -d learning_lab -f day_109_monitoring_fundamentals.sql
```
The SQL script creates day-specific objects and uses sample data. Review the statements before running them in a shared database.

## Validation and operational safeguards
- Names and required measurements are validated before analysis.
- Numeric inputs must be finite and valid for the relevant calculation.
- Operational states are explicit so that warnings are not silently treated as success.
- SQL constraints, foreign keys, and indexes protect data quality and support common lookups.
- Sample values are illustrative; they are not cloud-provider measurements or a production SLO.
- No program provisions resources, changes a cloud account, deploys an application, or sends a real alert.

## Complexity and scaling
The sample analyzers process a fixed list of records. Most passes run in **O(n)** time and use **O(n)** space for indexes, counters, or grouped output, where *n* is the number of input records. Sorting workflow stages or timelines costs **O(n log n)**. A production observability or delivery platform also depends on ingestion throughput, retention, index cardinality, sampling, and remote API limits.

## Practical exercises
1. Add another service or infrastructure component and validate that the report includes it.
2. Change one sample value across a warning or failure boundary and explain why the decision changes.
3. Add an explicit test for missing data, duplicate identifiers, or an invalid state.
4. Compare the program output with the PostgreSQL report and identify any differences.
5. Document one operational risk that would remain even when every sample check passes.

## Expected learning outcome
You should be able to explain the selected infrastructure concept, interpret the generated evidence, describe what the code validates, identify limitations of the simulation, and outline how the same design would be connected to a real cloud platform.

## Further reading
- [GitHub Actions documentation](https://docs.github.com/actions)
- [Prometheus documentation](https://prometheus.io/docs/introduction/overview/)
- [Elastic documentation](https://www.elastic.co/guide/index.html)
- [OpenTelemetry documentation](https://opentelemetry.io/docs/)
- [Google SRE books](https://sre.google/books/)

Only the references relevant to this day's topic are intended as the next reading step.