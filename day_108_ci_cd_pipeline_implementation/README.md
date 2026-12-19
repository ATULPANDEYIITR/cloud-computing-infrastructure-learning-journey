# Day 108: CI/CD Pipeline Implementation

## Learning objective
Implement an end-to-end delivery pipeline that validates source code, builds a container image, scans it, publishes an immutable artifact, and deploys only after required quality gates pass.

**Tools and concepts:** GitHub Actions, Docker

## Topics covered
1. workflow triggers and runners
2. job dependencies and stage ordering
3. unit and integration tests
4. container image build and tagging
5. image vulnerability scanning
6. registry authentication and publishing
7. deployment gates, environments, and rollback

## Scenario and architecture
This day uses a small, deterministic cloud-operations scenario. The sample records represent the kind of evidence an infrastructure team would collect while operating a real service. The program implementations validate the input, calculate a topic-relevant summary, and print the underlying records so that the decision can be inspected rather than accepted as a black box.

## Pipeline workflow and release gates
The simulated workflow is deliberately ordered: source validation, unit tests, dependency audit, Docker build, image scan, then staging deployment. A stage declares its prerequisites. A stage is considered complete only when its prerequisites are complete and its result is PASS. This models a dependency graph rather than treating a workflow as an unordered checklist.

A real GitHub Actions workflow would use a checkout action, pinned runtime setup, dependency caching, test commands, Docker Buildx, registry login through short-lived secrets, image scanning, and an environment-protected deploy job. Publish an immutable tag based on the commit SHA and retain the image digest. Never place credentials in source code or logs.

The example is a simulator. It does not push a container to a real registry or deploy to a cluster.

## Files
- `day_108_ci_cd_pipeline_implementation.py`: Python implementation with input checks and a readable analysis report.
- `day_108_ci_cd_pipeline_implementation.js`: JavaScript implementation using Node.js built-ins only.
- `day_108_ci_cd_pipeline_implementation.cpp`: C++17 implementation using the standard library.
- `Day108Scenario.java`: Java 17 implementation using records and collections.
- `day_108_ci_cd_pipeline_implementation.sql`: PostgreSQL schema, representative rows, indexes, views, and analysis queries.

## Run the implementations

### Python 3.10+
```bash
python day_108_ci_cd_pipeline_implementation.py
python day_108_ci_cd_pipeline_implementation.py --strict
```
No third-party Python packages are required.

### Node.js 18+
```bash
node day_108_ci_cd_pipeline_implementation.js
node day_108_ci_cd_pipeline_implementation.js --strict
```

### C++17
```bash
g++ -std=c++17 -O2 -Wall -Wextra day_108_ci_cd_pipeline_implementation.cpp -o day108
./day108
```
On Windows PowerShell, run `.\day108.exe` after compiling with a Windows C++ compiler.

### Java 17
```bash
javac Day108Scenario.java
java Day108Scenario
```

### PostgreSQL 13+
Connect to a development database and execute:
```bash
psql -U postgres -d learning_lab -f day_108_ci_cd_pipeline_implementation.sql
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