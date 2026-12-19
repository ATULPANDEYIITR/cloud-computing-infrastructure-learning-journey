-- Day 109: Monitoring Fundamentals
-- PostgreSQL learning schema and sample observations.
-- This script is self-contained and uses PostgreSQL identity columns and JSONB.
BEGIN;

CREATE TABLE IF NOT EXISTS day109_metric_samples (
    sample_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    metric_name TEXT NOT NULL,
    service_name TEXT NOT NULL,
    metric_group TEXT NOT NULL,
    observed_value NUMERIC(14,4) NOT NULL,
    warning_limit NUMERIC(14,4) NOT NULL,
    critical_limit NUMERIC(14,4) NOT NULL,
    unit TEXT NOT NULL,
    direction TEXT NOT NULL CHECK (direction IN ('LOWER_BETTER','HIGHER_BETTER')),
    sampled_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK (warning_limit <> critical_limit)
);
INSERT INTO day109_metric_samples(metric_name,service_name,metric_group,observed_value,warning_limit,critical_limit,unit,direction)
VALUES
('cpu_utilization','api','compute',82,75,90,'percent','LOWER_BETTER'),
('memory_utilization','worker','compute',71,80,92,'percent','LOWER_BETTER'),
('disk_utilization','database','storage',88,80,95,'percent','LOWER_BETTER'),
('p95_latency','api','application',260,200,400,'milliseconds','LOWER_BETTER'),
('error_rate','api','application',0.7,1,3,'percent','LOWER_BETTER'),
('availability','platform','reliability',99.97,99.9,99.5,'percent','HIGHER_BETTER');
CREATE INDEX IF NOT EXISTS idx_day109_metric_recent ON day109_metric_samples(metric_name,sampled_at DESC);
CREATE OR REPLACE VIEW day109_metric_health AS
SELECT *,
CASE
 WHEN direction='LOWER_BETTER' AND observed_value>=critical_limit THEN 'CRITICAL'
 WHEN direction='LOWER_BETTER' AND observed_value>=warning_limit THEN 'WARNING'
 WHEN direction='HIGHER_BETTER' AND observed_value<=critical_limit THEN 'CRITICAL'
 WHEN direction='HIGHER_BETTER' AND observed_value<=warning_limit THEN 'WARNING'
 ELSE 'NORMAL'
END AS health_state
FROM day109_metric_samples;
SELECT metric_name,service_name,observed_value,unit,health_state
FROM day109_metric_health ORDER BY metric_group,metric_name;
SELECT health_state,COUNT(*) AS metric_count
FROM day109_metric_health GROUP BY health_state ORDER BY health_state;
-- In production, scrape frequently, preserve labels carefully, and use alert
-- rules with a duration window to avoid paging on a single noisy sample.
COMMIT;
