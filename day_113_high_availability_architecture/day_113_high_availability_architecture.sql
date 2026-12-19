-- Day 113: High Availability Architecture | multi-zone capacity model
BEGIN;
CREATE TABLE IF NOT EXISTS day113_ha_nodes(
 node_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,node_name TEXT NOT NULL UNIQUE,
 availability_zone TEXT NOT NULL,capacity_units INTEGER NOT NULL CHECK(capacity_units>=0),
 health_state TEXT NOT NULL CHECK(health_state IN('HEALTHY','UNAVAILABLE','MAINTENANCE')),
 receives_traffic BOOLEAN NOT NULL DEFAULT FALSE
);
INSERT INTO day113_ha_nodes(node_name,availability_zone,capacity_units,health_state,receives_traffic) VALUES
('api-node-a1','zone-a',80,'HEALTHY',TRUE),('api-node-a2','zone-a',80,'UNAVAILABLE',FALSE),
('api-node-b1','zone-b',80,'HEALTHY',TRUE),('api-node-c1','zone-c',80,'HEALTHY',TRUE);
CREATE INDEX IF NOT EXISTS idx_day113_ha_zone_health ON day113_ha_nodes(availability_zone,health_state);
SELECT availability_zone,COUNT(*) AS node_count,
 SUM(capacity_units) FILTER(WHERE health_state='HEALTHY') AS available_capacity
FROM day113_ha_nodes GROUP BY availability_zone ORDER BY availability_zone;
SELECT SUM(capacity_units) FILTER(WHERE health_state='HEALTHY') AS total_healthy_capacity,
 180 AS illustrative_demand,
 SUM(capacity_units) FILTER(WHERE health_state='HEALTHY')-180 AS headroom
FROM day113_ha_nodes;
SELECT node_name,availability_zone,health_state,
 CASE WHEN health_state='HEALTHY' THEN 'ELIGIBLE' ELSE 'REMOVE FROM ROTATION' END AS routing_decision
FROM day113_ha_nodes ORDER BY availability_zone,node_name;
COMMIT;