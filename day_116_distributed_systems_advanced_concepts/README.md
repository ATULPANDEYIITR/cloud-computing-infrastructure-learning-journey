# Day 116: Distributed Systems Advanced Concepts

## Learning objective
Apply the CAP theorem carefully, calculate quorum requirements, and inspect a simplified leader-election result while distinguishing consensus from eventual convergence.

**Tools and focus:** etcd, Redis Concepts

## Topics covered
1. CAP theorem under network partition
2. majority quorum and voting
3. leader election and terms
4. consensus safety and liveness
5. eventual consistency and anti-entropy
6. split-brain prevention and fencing

## CAP, quorum, and leader election
The CAP theorem describes a trade-off during a network partition: a distributed data system cannot guarantee both linearizable consistency and availability for every request. A CP design can reject or delay operations that cannot be safely coordinated. An AP design can continue serving selected operations while accepting that replicas may diverge and require reconciliation.

A majority quorum for *N* voting members is floor(N / 2) + 1. A leader-election algorithm must prevent two leaders from successfully acting in the same term. Consensus protocols add rules for terms, log matching, durable votes, timeouts, and membership changes. The sample shows a three-vote majority in a five-node cluster with two nodes isolated. The code is a simplified vote-count model, not a Raft or Paxos implementation.

## Files
- `day_116_distributed_systems_advanced_concepts.py`: Python model with validation and topic calculations.
- `day_116_distributed_systems_advanced_concepts.js`: Node.js equivalent.
- `day_116_distributed_systems_advanced_concepts.cpp`: C++17 evidence summary.
- `Day116Scenario.java`: Java 17 evidence summary.
- `day_116_distributed_systems_advanced_concepts.sql`: PostgreSQL schema, sample observations, indexes, and queries.

## Execution
Python 3.10+: `python day_116_distributed_systems_advanced_concepts.py`

Node.js 18+: `node day_116_distributed_systems_advanced_concepts.js`

C++17: `g++ -std=c++17 -O2 -Wall -Wextra day_116_distributed_systems_advanced_concepts.cpp -o day116` then `./day116`.

Java 17: `javac Day116Scenario.java` then `java Day116Scenario`.

PostgreSQL 13+: `psql -U postgres -d learning_lab -f day_116_distributed_systems_advanced_concepts.sql`.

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