-- Day 116: Advanced Distributed Systems | leader election and quorum evidence
BEGIN;
CREATE TABLE IF NOT EXISTS day116_consensus_nodes(
 node_id TEXT PRIMARY KEY,cluster_term BIGINT NOT NULL CHECK(cluster_term>=0),
 node_role TEXT NOT NULL CHECK(node_role IN('LEADER','FOLLOWER','CANDIDATE')),
 is_healthy BOOLEAN NOT NULL,vote_granted BOOLEAN NOT NULL,
 last_contact_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
INSERT INTO day116_consensus_nodes(node_id,cluster_term,node_role,is_healthy,vote_granted) VALUES
('node-1',9,'LEADER',TRUE,TRUE),('node-2',9,'FOLLOWER',TRUE,TRUE),
('node-3',9,'FOLLOWER',TRUE,TRUE),('node-4',8,'FOLLOWER',FALSE,FALSE),
('node-5',8,'FOLLOWER',FALSE,FALSE);
CREATE INDEX IF NOT EXISTS idx_day116_consensus_term ON day116_consensus_nodes(cluster_term,is_healthy);
SELECT cluster_term,COUNT(*) FILTER(WHERE is_healthy) AS healthy_nodes,
 COUNT(*) FILTER(WHERE is_healthy AND vote_granted) AS votes,
 COUNT(*) FILTER(WHERE node_role='LEADER' AND is_healthy) AS active_leaders
FROM day116_consensus_nodes GROUP BY cluster_term ORDER BY cluster_term DESC;
SELECT COUNT(*) FILTER(WHERE is_healthy AND vote_granted)>=3 AS majority_quorum_reached,
 COUNT(*) FILTER(WHERE node_role='LEADER' AND is_healthy)=1 AS exactly_one_leader
FROM day116_consensus_nodes;
-- A real consensus protocol requires term rules, log matching, durable state,
-- timeouts, membership rules, and fencing to prevent stale leaders.
COMMIT;