/*
    CI/CD Fundamentals - PostgreSQL Implementation

    Demonstrates:
    1. Pipeline execution tracking
    2. Build management
    3. Automated testing
    4. Artifact packaging
    5. Deployment management
    6. Pipeline failure handling
*/

BEGIN;

-- ==========================================
-- 1. ENVIRONMENT CONFIGURATION
-- ==========================================

CREATE TABLE IF NOT EXISTS cicd_environments (
    environment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    environment_name VARCHAR(30) NOT NULL UNIQUE,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT valid_environment_name CHECK (
        environment_name IN (
            'development',
            'staging',
            'production'
        )
    )
);

INSERT INTO cicd_environments (environment_name)
VALUES
    ('development'),
    ('staging'),
    ('production')
ON CONFLICT (environment_name) DO NOTHING;


-- ==========================================
-- 2. PIPELINE EXECUTION TABLE
-- ==========================================

CREATE TABLE IF NOT EXISTS cicd_pipelines (
    pipeline_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    environment_id BIGINT NOT NULL
        REFERENCES cicd_environments(environment_id),

    pipeline_status VARCHAR(20) NOT NULL DEFAULT 'PENDING',

    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    completed_at TIMESTAMPTZ,

    CONSTRAINT valid_pipeline_status CHECK (
        pipeline_status IN (
            'PENDING',
            'RUNNING',
            'SUCCESS',
            'FAILED'
        )
    ),

    CONSTRAINT valid_pipeline_dates CHECK (
        completed_at IS NULL OR completed_at >= started_at
    )
);


-- ==========================================
-- 3. PIPELINE STAGES
-- ==========================================

CREATE TABLE IF NOT EXISTS cicd_stages (
    stage_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    pipeline_id UUID NOT NULL
        REFERENCES cicd_pipelines(pipeline_id)
        ON DELETE CASCADE,

    stage_name VARCHAR(30) NOT NULL,

    stage_status VARCHAR(20) NOT NULL,

    stage_message TEXT,

    executed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_stage_name CHECK (
        stage_name IN (
            'BUILD',
            'TEST',
            'PACKAGE',
            'DEPLOY'
        )
    ),

    CONSTRAINT valid_stage_status CHECK (
        stage_status IN (
            'PENDING',
            'RUNNING',
            'SUCCESS',
            'FAILED'
        )
    ),

    CONSTRAINT unique_pipeline_stage
        UNIQUE (pipeline_id, stage_name)
);


-- ==========================================
-- 4. BUILD ARTIFACTS
-- ==========================================

CREATE TABLE IF NOT EXISTS cicd_artifacts (
    artifact_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    pipeline_id UUID NOT NULL UNIQUE
        REFERENCES cicd_pipelines(pipeline_id)
        ON DELETE CASCADE,

    artifact_name VARCHAR(255) NOT NULL,

    checksum VARCHAR(64) NOT NULL,

    package_status VARCHAR(20) NOT NULL DEFAULT 'CREATED',

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_package_status CHECK (
        package_status IN (
            'CREATED',
            'READY',
            'FAILED'
        )
    ),

    CONSTRAINT valid_artifact_checksum CHECK (
        checksum ~ '^[a-f0-9]{64}$'
    )
);


-- ==========================================
-- 5. DEPLOYMENT RECORDS
-- ==========================================

CREATE TABLE IF NOT EXISTS cicd_deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    pipeline_id UUID NOT NULL
        REFERENCES cicd_pipelines(pipeline_id)
        ON DELETE CASCADE,

    environment_id BIGINT NOT NULL
        REFERENCES cicd_environments(environment_id),

    deployment_status VARCHAR(20) NOT NULL,

    deployed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_deployment_status CHECK (
        deployment_status IN (
            'DEPLOYED',
            'FAILED'
        )
    ),

    CONSTRAINT unique_pipeline_deployment
        UNIQUE (pipeline_id)
);


-- ==========================================
-- 6. PIPELINE EXECUTION FUNCTION
-- ==========================================

CREATE OR REPLACE FUNCTION execute_cicd_pipeline(
    p_environment VARCHAR(30),
    p_fail_tests BOOLEAN DEFAULT FALSE
)
RETURNS UUID
LANGUAGE plpgsql
AS $$
DECLARE
    v_pipeline_id UUID;
    v_environment_id BIGINT;
    v_checksum VARCHAR(64);
    v_passed INTEGER;
    v_total INTEGER := 4;
    v_status VARCHAR(20) := 'RUNNING';
BEGIN

    -- Validate environment.

    SELECT environment_id
    INTO v_environment_id
    FROM cicd_environments
    WHERE environment_name = p_environment
      AND is_active = TRUE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Invalid or inactive environment: %',
            p_environment;
    END IF;

    -- Create pipeline execution.

    INSERT INTO cicd_pipelines (
        environment_id,
        pipeline_status
    )
    VALUES (
        v_environment_id,
        'RUNNING'
    )
    RETURNING pipeline_id INTO v_pipeline_id;


    -- ======================================
    -- BUILD STAGE
    -- ======================================

    INSERT INTO cicd_stages (
        pipeline_id,
        stage_name,
        stage_status,
        stage_message
    )
    VALUES (
        v_pipeline_id,
        'BUILD',
        'SUCCESS',
        'Application build completed successfully.'
    );

    -- Generate SHA-256 checksum.

    v_checksum := encode(
        digest(
            'demo-application-1.0.0-' || p_environment,
            'sha256'
        ),
        'hex'
    );

    INSERT INTO cicd_artifacts (
        pipeline_id,
        artifact_name,
        checksum,
        package_status
    )
    VALUES (
        v_pipeline_id,
        'application-1.0.0.json',
        v_checksum,
        'CREATED'
    );


    -- ======================================
    -- TEST STAGE
    -- ======================================

    v_passed := CASE
        WHEN p_fail_tests THEN 3
        ELSE 4
    END;

    IF v_passed <> v_total THEN

        INSERT INTO cicd_stages (
            pipeline_id,
            stage_name,
            stage_status,
            stage_message
        )
        VALUES (
            v_pipeline_id,
            'TEST',
            'FAILED',
            'Automated testing failed: '
            || v_passed || '/' || v_total
            || ' checks passed.'
        );

        v_status := 'FAILED';

    ELSE

        INSERT INTO cicd_stages (
            pipeline_id,
            stage_name,
            stage_status,
            stage_message
        )
        VALUES (
            v_pipeline_id,
            'TEST',
            'SUCCESS',
            'All automated tests passed.'
        );

    END IF;


    -- ======================================
    -- PACKAGE STAGE
    -- ======================================

    IF v_status = 'RUNNING' THEN

        UPDATE cicd_artifacts
        SET package_status = 'READY'
        WHERE pipeline_id = v_pipeline_id;

        INSERT INTO cicd_stages (
            pipeline_id,
            stage_name,
            stage_status,
            stage_message
        )
        VALUES (
            v_pipeline_id,
            'PACKAGE',
            'SUCCESS',
            'Artifact packaged successfully.'
        );

    END IF;


    -- ======================================
    -- DEPLOYMENT STAGE
    -- ======================================

    IF v_status = 'RUNNING' THEN

        INSERT INTO cicd_deployments (
            pipeline_id,
            environment_id,
            deployment_status
        )
        SELECT
            v_pipeline_id,
            v_environment_id,
            'DEPLOYED'
        WHERE EXISTS (
            SELECT 1
            FROM cicd_artifacts
            WHERE pipeline_id = v_pipeline_id
              AND package_status = 'READY'
        );

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Deployment blocked: artifact not ready.';
        END IF;

        INSERT INTO cicd_stages (
            pipeline_id,
            stage_name,
            stage_status,
            stage_message
        )
        VALUES (
            v_pipeline_id,
            'DEPLOY',
            'SUCCESS',
            'Application deployed to ' || p_environment || '.'
        );

        v_status := 'SUCCESS';

    END IF;


    -- ======================================
    -- FINAL PIPELINE STATUS
    -- ======================================

    UPDATE cicd_pipelines
    SET
        pipeline_status = v_status,
        completed_at = NOW()
    WHERE pipeline_id = v_pipeline_id;

    RETURN v_pipeline_id;

END;
$$;


-- ==========================================
-- 7. EXECUTION EXAMPLES
-- ==========================================

-- Successful staging pipeline.
SELECT execute_cicd_pipeline(
    'staging',
    FALSE
) AS successful_pipeline_id;


-- Successful development pipeline.
SELECT execute_cicd_pipeline(
    'development',
    FALSE
) AS development_pipeline_id;


-- Simulated testing failure.
SELECT execute_cicd_pipeline(
    'staging',
    TRUE
) AS failed_pipeline_id;


-- ==========================================
-- 8. PIPELINE EXECUTION REPORT
-- ==========================================

CREATE OR REPLACE VIEW cicd_pipeline_report AS
SELECT
    p.pipeline_id,
    e.environment_name,
    p.pipeline_status,
    p.started_at,
    p.completed_at,

    COUNT(s.stage_id) AS total_stages,

    COUNT(s.stage_id) FILTER (
        WHERE s.stage_status = 'SUCCESS'
    ) AS successful_stages,

    COUNT(s.stage_id) FILTER (
        WHERE s.stage_status = 'FAILED'
    ) AS failed_stages,

    a.artifact_name,
    a.checksum,
    a.package_status,

    d.deployment_status

FROM cicd_pipelines p

JOIN cicd_environments e
    ON e.environment_id = p.environment_id

LEFT JOIN cicd_stages s
    ON s.pipeline_id = p.pipeline_id

LEFT JOIN cicd_artifacts a
    ON a.pipeline_id = p.pipeline_id

LEFT JOIN cicd_deployments d
    ON d.pipeline_id = p.pipeline_id

GROUP BY
    p.pipeline_id,
    e.environment_name,
    p.pipeline_status,
    p.started_at,
    p.completed_at,
    a.artifact_name,
    a.checksum,
    a.package_status,
    d.deployment_status;


-- ==========================================
-- 9. QUERY PIPELINE RESULTS
-- ==========================================

SELECT *
FROM cicd_pipeline_report
ORDER BY started_at DESC;


-- ==========================================
-- 10. QUERY INDIVIDUAL STAGES
-- ==========================================

SELECT
    p.pipeline_id,
    s.stage_name,
    s.stage_status,
    s.stage_message,
    s.executed_at

FROM cicd_stages s

JOIN cicd_pipelines p
    ON p.pipeline_id = s.pipeline_id

ORDER BY
    p.started_at DESC,
    s.executed_at ASC;


COMMIT;
