-- Day 119: Hybrid, Multi-Cloud and FinOps | resource cost allocation
BEGIN;
CREATE TABLE IF NOT EXISTS day119_cloud_resources(
 resource_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,resource_name TEXT NOT NULL UNIQUE,
 provider TEXT NOT NULL CHECK(provider IN('AWS','Azure','GCP','Private')),
 service_name TEXT NOT NULL,environment TEXT NOT NULL,
 monthly_cost NUMERIC(14,2) NOT NULL CHECK(monthly_cost>=0),
 utilization_pct NUMERIC(6,2) NOT NULL CHECK(utilization_pct BETWEEN 0 AND 100),
 owner_tag TEXT,cost_center_tag TEXT,measured_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
INSERT INTO day119_cloud_resources(resource_name,provider,service_name,environment,monthly_cost,utilization_pct,owner_tag,cost_center_tag) VALUES
('aws-compute-prod','AWS','compute','production',1450,68,'platform','CC-100'),
('azure-database-prod','Azure','database','production',980,42,'data','CC-200'),
('gcp-analytics-dev','GCP','analytics','development',620,12,NULL,'CC-300'),
('private-storage','Private','storage','shared',760,35,'infrastructure','CC-100'),
('aws-test-cluster','AWS','kubernetes','testing',420,8,'platform','CC-100');
CREATE INDEX IF NOT EXISTS idx_day119_cost_provider ON day119_cloud_resources(provider,environment);
SELECT provider,SUM(monthly_cost) AS monthly_spend
FROM day119_cloud_resources GROUP BY provider ORDER BY monthly_spend DESC;
SELECT resource_name,provider,monthly_cost,utilization_pct
FROM day119_cloud_resources WHERE utilization_pct<20 ORDER BY monthly_cost DESC;
SELECT resource_name,provider FROM day119_cloud_resources
WHERE owner_tag IS NULL OR cost_center_tag IS NULL;
SELECT SUM(monthly_cost) AS total_monthly_spend,5000::NUMERIC AS illustrative_budget,
       5000-SUM(monthly_cost) AS budget_headroom
FROM day119_cloud_resources;
-- Rightsizing estimates must preserve availability, performance, resilience, and licensing constraints.
COMMIT;