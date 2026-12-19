-- Day 108: CI/CD Pipeline Implementation
-- PostgreSQL learning schema and sample observations.
-- Rerunnable: each execution creates a new run and attaches all stages to that run.
BEGIN;

CREATE TABLE IF NOT EXISTS day108_pipeline_runs (
    run_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    commit_sha VARCHAR(64) NOT NULL,
    environment VARCHAR(20) NOT NULL CHECK (environment IN ('development','staging','production')),
    status VARCHAR(16) NOT NULL CHECK (status IN ('PENDING','RUNNING','SUCCESS','FAILED')),
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    completed_at TIMESTAMPTZ,
    CHECK (completed_at IS NULL OR completed_at >= started_at)
);
CREATE TABLE IF NOT EXISTS day108_pipeline_stages (
    stage_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_id BIGINT NOT NULL REFERENCES day108_pipeline_runs(run_id) ON DELETE CASCADE,
    stage_name TEXT NOT NULL,
    sequence_no INTEGER NOT NULL CHECK (sequence_no > 0),
    status TEXT NOT NULL CHECK (status IN ('PENDING','RUNNING','PASS','FAIL','SKIPPED')),
    prerequisite TEXT,
    artifact_reference TEXT,
    details TEXT NOT NULL,
    UNIQUE (run_id, stage_name),
    UNIQUE (run_id, sequence_no)
);

WITH inserted_run AS (
    INSERT INTO day108_pipeline_runs(commit_sha,environment,status,completed_at)
    VALUES ('a81c9d6e','staging','SUCCESS',NOW())
    RETURNING run_id
)
INSERT INTO day108_pipeline_stages(
    run_id,stage_name,sequence_no,status,prerequisite,artifact_reference,details
)
SELECT inserted_run.run_id, stage_data.stage_name, stage_data.sequence_no,
       stage_data.status, stage_data.prerequisite, stage_data.artifact_reference,
       stage_data.details
FROM inserted_run
CROSS JOIN (VALUES
    ('source-validation',1,'PASS',NULL,NULL,'Checkout and static source validation completed.'),
    ('unit-tests',2,'PASS','source-validation',NULL,'128 unit tests passed.'),
    ('dependency-audit',3,'PASS','unit-tests',NULL,'No blocking dependency advisory in sample data.'),
    ('docker-build',4,'PASS','dependency-audit','registry.example/app:a81c9d6e','Image tagged with immutable commit identifier.'),
    ('image-scan',5,'PASS','docker-build',NULL,'No critical image finding in sample data.'),
    ('publish-and-deploy-staging',6,'PASS','image-scan','sha256:demo-digest','Image published and deployed to staging.')
) AS stage_data(stage_name,sequence_no,status,prerequisite,artifact_reference,details);

CREATE INDEX IF NOT EXISTS idx_day108_stage_run_sequence
    ON day108_pipeline_stages(run_id,sequence_no);

CREATE OR REPLACE VIEW day108_pipeline_gate_report AS
SELECT r.run_id,r.commit_sha,r.environment,
       COUNT(s.stage_id) AS stage_count,
       COUNT(*) FILTER (WHERE s.status='PASS') AS passed_stages,
       COUNT(*) FILTER (WHERE s.status='FAIL') AS failed_stages,
       COALESCE(BOOL_AND(s.status='PASS'),FALSE) AS all_gates_passed,
       CASE WHEN COALESCE(BOOL_AND(s.status='PASS'),FALSE)
            THEN 'ELIGIBLE' ELSE 'BLOCKED' END AS deployment_decision
FROM day108_pipeline_runs r
LEFT JOIN day108_pipeline_stages s USING(run_id)
GROUP BY r.run_id,r.commit_sha,r.environment;

SELECT * FROM day108_pipeline_gate_report ORDER BY run_id DESC;
SELECT s.sequence_no,s.stage_name,s.status,s.prerequisite,s.artifact_reference
FROM day108_pipeline_stages s
WHERE s.run_id=(SELECT MAX(run_id) FROM day108_pipeline_runs)
ORDER BY s.sequence_no;

-- Production extension: add protected-environment approval, signed provenance,
-- rollback history, and registry digest verification before production deployment.
COMMIT;
