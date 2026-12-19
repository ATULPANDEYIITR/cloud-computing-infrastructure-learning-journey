-- Day 115: Distributed Systems Fundamentals | replicated node state
BEGIN;
CREATE TABLE IF NOT EXISTS day115_replica_state(
 replica_id TEXT PRIMARY KEY,partition_name TEXT NOT NULL,node_name TEXT NOT NULL UNIQUE,
 data_version BIGINT NOT NULL CHECK(data_version>=0),is_available BOOLEAN NOT NULL,
 observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
INSERT INTO day115_replica_state(replica_id,partition_name,node_name,data_version,is_available) VALUES
('r-a','partition-0','node-a',12,TRUE),('r-b','partition-0','node-b',12,TRUE),
('r-c','partition-0','node-c',11,TRUE),('r-d','partition-1','node-d',8,TRUE),
('r-e','partition-1','node-e',8,FALSE);
CREATE INDEX IF NOT EXISTS idx_day115_replica_partition ON day115_replica_state(partition_name,is_available);
SELECT partition_name,COUNT(*) AS total_replicas,
 COUNT(*) FILTER(WHERE is_available) AS reachable_replicas,
 MIN(data_version) FILTER(WHERE is_available) AS minimum_reachable_version,
 MAX(data_version) FILTER(WHERE is_available) AS maximum_reachable_version
FROM day115_replica_state GROUP BY partition_name ORDER BY partition_name;
SELECT partition_name,
 COUNT(*) FILTER(WHERE is_available)>=2 AS illustrative_read_quorum
FROM day115_replica_state GROUP BY partition_name;
-- Quorum availability alone does not prove linearizability; writes also need
-- version, leader, conflict, and acknowledgement rules.
COMMIT;