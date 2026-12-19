-- Day 120: Extreme Advanced Cloud Infrastructure Capstone | architecture scorecard
BEGIN;
CREATE TABLE IF NOT EXISTS day120_capstone_components(
 component_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,component_name TEXT NOT NULL UNIQUE,
 architecture_layer TEXT NOT NULL,readiness_score NUMERIC(5,2) NOT NULL CHECK(readiness_score BETWEEN 0 AND 100),
 target_score NUMERIC(5,2) NOT NULL CHECK(target_score BETWEEN 0 AND 100),
 weight NUMERIC(6,4) NOT NULL CHECK(weight>0),is_required BOOLEAN NOT NULL,
 assessment_status TEXT NOT NULL CHECK(assessment_status IN('PASS','WARNING','FAIL')),
 evidence TEXT NOT NULL
);
INSERT INTO day120_capstone_components(component_name,architecture_layer,readiness_score,target_score,weight,is_required,assessment_status,evidence) VALUES
('network-foundation','platform',98,90,0.12,TRUE,'PASS','Private network segmentation and controlled ingress.'),
('compute-and-kubernetes','platform',92,85,0.14,TRUE,'PASS','Multi-zone worker capacity and Kubernetes orchestration.'),
('storage-and-data','data',88,85,0.12,TRUE,'PASS','Encryption, replication, backup, and restore.'),
('infrastructure-as-code','automation',94,85,0.10,TRUE,'PASS','Reusable Terraform modules and Ansible configuration.'),
('ci-cd-and-supply-chain','delivery',90,85,0.10,TRUE,'PASS','Tests, image scan, signing, and deployment gates.'),
('identity-and-security','security',86,90,0.12,TRUE,'WARNING','Key rotation evidence requires improvement.'),
('observability-and-sre','operations',84,80,0.10,TRUE,'PASS','Metrics, logs, traces, and SLO dashboards.'),
('disaster-recovery','resilience',76,85,0.10,TRUE,'WARNING','Multi-region recovery exercise evidence is below target.'),
('finops-governance','governance',91,80,0.10,TRUE,'PASS','Budgets, tags, allocation, and rightsizing review.');
CREATE TABLE IF NOT EXISTS day120_capstone_cost(
 cost_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 monthly_cost NUMERIC(14,2) NOT NULL CHECK(monthly_cost>=0),
 monthly_budget NUMERIC(14,2) NOT NULL CHECK(monthly_budget>=0),
 assessed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
INSERT INTO day120_capstone_cost(monthly_cost,monthly_budget) VALUES(17800,20000);
CREATE OR REPLACE VIEW day120_capstone_readiness AS
SELECT ROUND(SUM(readiness_score*weight)/SUM(weight),2) AS weighted_readiness_pct,
 COUNT(*) FILTER(WHERE readiness_score<target_score) AS below_target_count,
 COUNT(*) FILTER(WHERE is_required AND readiness_score<target_score) AS required_gaps,
 COUNT(*) FILTER(WHERE assessment_status='FAIL') AS failed_controls
FROM day120_capstone_components;
SELECT * FROM day120_capstone_readiness;
SELECT architecture_layer,component_name,readiness_score,target_score,weight,assessment_status,evidence
FROM day120_capstone_components ORDER BY architecture_layer,component_name;
SELECT monthly_cost,monthly_budget,monthly_budget-monthly_cost AS budget_headroom,
       (monthly_cost<=monthly_budget) AS within_budget
FROM day120_capstone_cost ORDER BY assessed_at DESC LIMIT 1;
-- This assessment is a design-review aid, not a certification or proof of production readiness.
COMMIT;
