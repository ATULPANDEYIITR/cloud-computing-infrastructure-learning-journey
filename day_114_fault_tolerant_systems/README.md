# Day 114: Fault-Tolerant Systems

## Learning objective
Evaluate retry policies, exponential backoff, circuit breakers, and bulkheads so that transient failures do not cascade into a larger service outage.

**Tools and focus:** Resilience Patterns

## Topics covered
1. failure detection and failure domains
2. bounded retries and exponential backoff
3. circuit breaker closed, open, and half-open states
4. bulkhead isolation and concurrency limits
5. timeouts and graceful degradation
6. idempotency and retry safety

## Resilience patterns
A retry is useful for a transient failure, but unbounded retries can amplify load. Use a total deadline, a small attempt limit, exponential backoff, and jitter. Retry only operations that are safe to repeat or protected by idempotency keys.

A circuit breaker has three states. CLOSED allows calls and tracks failures. OPEN rejects calls quickly while a cooldown runs. HALF-OPEN permits a limited probe; success closes the breaker and failure reopens it. A bulkhead limits concurrency or queue capacity so one slow dependency cannot consume every worker. Graceful degradation preserves essential functions when optional dependencies are unavailable.

The Python and JavaScript implementations simulate consecutive failures, a half-open probe, retry delays, and a bounded worker pool. The SQL implementation stores attempts for later analysis.

## Files
- `day_114_fault_tolerant_systems.py`: Python model with validation and topic calculations.
- `day_114_fault_tolerant_systems.js`: Node.js equivalent.
- `day_114_fault_tolerant_systems.cpp`: C++17 evidence summary.
- `Day114Scenario.java`: Java 17 evidence summary.
- `day_114_fault_tolerant_systems.sql`: PostgreSQL schema, sample observations, indexes, and queries.

## Execution
Python 3.10+: `python day_114_fault_tolerant_systems.py`

Node.js 18+: `node day_114_fault_tolerant_systems.js`

C++17: `g++ -std=c++17 -O2 -Wall -Wextra day_114_fault_tolerant_systems.cpp -o day114` then `./day114`.

Java 17: `javac Day114Scenario.java` then `java Day114Scenario`.

PostgreSQL 13+: `psql -U postgres -d learning_lab -f day_114_fault_tolerant_systems.sql`.

## Operational safeguards
Validate identifiers and numeric inputs before aggregation. Treat unavailable or stale nodes as unavailable, not as healthy. Retries must be bounded and safe for the operation being repeated. Do not interpret a simplified quorum or circuit-breaker simulation as a production protocol. Use monitoring and fault-injection tests before adopting a resilience policy.

## Complexity
The sample scans *n* records in O(n) time and uses O(n) space for grouping and evidence. A sorted report would require O(n log n). Real systems add network round trips, persistent log operations, scheduler delays, queue contention, and failure-detection uncertainty.

## Practical exercises
1. Change the failure sequence and show when the breaker opens.
2. Reduce the available replica count and recalculate quorum availability.
3. Change the cluster membership size and recompute a strict majority.
4. Add an explicit stale-read or duplicate-message scenario.
5. Explain which failures the simulator does not model.

## Expected outcome
You should be able to discuss failure isolation, retry safety, replication, quorum, partition behavior, and why real consensus protocols require more than a vote counter.

## Further reading
- [Google SRE books](https://sre.google/books/)
- [etcd documentation](https://etcd.io/docs/)
- [AWS Builders' Library](https://aws.amazon.com/builders-library/)
- [Redis documentation](https://redis.io/docs/)