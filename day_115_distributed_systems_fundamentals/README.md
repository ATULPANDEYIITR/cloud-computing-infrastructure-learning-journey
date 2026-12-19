# Day 115: Distributed Systems Fundamentals

## Learning objective
Model a replicated service across nodes, reason about partitions and replica availability, and compare consistency, availability, and communication trade-offs.

**Tools and focus:** Python, Distributed Systems Concepts

## Topics covered
1. nodes, messages, and network delays
2. replication and data copies
3. strong and eventual consistency
4. network partitions and partial failure
5. quorum reads and writes
6. idempotent operations and duplicate delivery

## Replication, partitions, and quorum
Distributed systems place data and processing across independent nodes. Network delays, node restarts, packet loss, and partitions mean that a remote component can be unavailable even while local processes continue to run. Replication improves availability and durability, but creates a consistency problem when copies diverge.

The example groups replicas by partition, counts reachable copies, and compares the count with a simple read quorum. It also measures version skew between reachable replicas. A quorum count is an educational check, not proof of strong consistency. Production systems need a defined read and write protocol, conflict rules, durable acknowledgement, and recovery behavior.

## Files
- `day_115_distributed_systems_fundamentals.py`: Python model with validation and topic calculations.
- `day_115_distributed_systems_fundamentals.js`: Node.js equivalent.
- `day_115_distributed_systems_fundamentals.cpp`: C++17 evidence summary.
- `Day115Scenario.java`: Java 17 evidence summary.
- `day_115_distributed_systems_fundamentals.sql`: PostgreSQL schema, sample observations, indexes, and queries.

## Execution
Python 3.10+: `python day_115_distributed_systems_fundamentals.py`

Node.js 18+: `node day_115_distributed_systems_fundamentals.js`

C++17: `g++ -std=c++17 -O2 -Wall -Wextra day_115_distributed_systems_fundamentals.cpp -o day115` then `./day115`.

Java 17: `javac Day115Scenario.java` then `java Day115Scenario`.

PostgreSQL 13+: `psql -U postgres -d learning_lab -f day_115_distributed_systems_fundamentals.sql`.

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