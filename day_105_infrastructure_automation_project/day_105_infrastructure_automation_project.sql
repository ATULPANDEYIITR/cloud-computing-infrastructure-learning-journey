/*
===============================================================================
INFRASTRUCTURE AUTOMATION PROJECT
PostgreSQL 15+

Purpose:
    Manage infrastructure deployment metadata, Terraform module versions,
    environments, deployment history, and Ansible configuration execution.

This SQL implementation provides:
    1. Infrastructure environment management.
    2. Reusable Terraform module registry.
    3. Deployment lifecycle tracking.
    4. Ansible configuration execution tracking.
    5. Deployment validation.
    6. Audit history.
    7. Reporting views.

Security:
    - Deployment records use foreign keys and CHECK constraints.
    - Passwords, private keys and cloud credentials are not stored.
    - Deployment operations are recorded transactionally.
===============================================================================
*/

BEGIN;

CREATE SCHEMA IF NOT EXISTS infrastructure;

SET search_path TO infrastructure, public;

-- ---------------------------------------------------------------------------
-- 1. ENUM TYPES
-- ---------------------------------------------------------------------------

CREATE TYPE deployment_environment AS ENUM (
    'development',
    'staging',
    'production'
);

CREATE TYPE deployment_status AS ENUM (
    'pending',
    'planning',
    'planned',
    'deploying',
    'deployed',
    'configuring',
    'configured',
    'failed',
    'destroyed'
);

CREATE TYPE automation_status AS ENUM (
    'pending',
    'running',
    'successful',
    'failed'
);

-- ---------------------------------------------------------------------------
-- 2. ENVIRONMENT TABLE
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS environments (
    environment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    environment_name deployment_environment NOT NULL UNIQUE,

    cloud_provider VARCHAR(30) NOT NULL DEFAULT 'AWS',

    cloud_region VARCHAR(100) NOT NULL DEFAULT 'ap-south-1',

    infrastructure_description TEXT,

    is_active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_cloud_provider
        CHECK (cloud_provider IN ('AWS', 'AZURE', 'GCP')),

    CONSTRAINT valid_cloud_region
        CHECK (
            cloud_region ~ '^[a-zA-Z0-9-]{2,100}$'
        )
);

-- ---------------------------------------------------------------------------
-- 3. TERRAFORM MODULE REGISTRY
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS terraform_modules (
    module_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    module_name VARCHAR(150) NOT NULL,

    module_version VARCHAR(50) NOT NULL,

    module_source TEXT NOT NULL,

    cloud_provider VARCHAR(30) NOT NULL DEFAULT 'AWS',

    description TEXT,

    is_active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT unique_module_version
        UNIQUE (module_name, module_version),

    CONSTRAINT valid_module_name
        CHECK (module_name ~ '^[a-zA-Z0-9_-]+$'),

    CONSTRAINT valid_module_version
        CHECK (
            module_version ~
            '^[0-9]+\.[0-9]+\.[0-9]+([+-][a-zA-Z0-9.-]+)?$'
        ),

    CONSTRAINT valid_module_source
        CHECK (length(trim(module_source)) > 0),

    CONSTRAINT valid_module_provider
        CHECK (cloud_provider IN ('AWS', 'AZURE', 'GCP'))
);

-- ---------------------------------------------------------------------------
-- 4. INFRASTRUCTURE DEPLOYMENT TABLE
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_name VARCHAR(150) NOT NULL,

    environment_id BIGINT NOT NULL
        REFERENCES environments(environment_id)
        ON DELETE RESTRICT,

    module_id BIGINT NOT NULL
        REFERENCES terraform_modules(module_id)
        ON DELETE RESTRICT,

    deployment_status deployment_status NOT NULL DEFAULT 'pending',

    terraform_version VARCHAR(30),

    infrastructure_region VARCHAR(100) NOT NULL,

    infrastructure_resource_id VARCHAR(255),

    public_ip INET,

    requested_by VARCHAR(150) NOT NULL,

    error_message TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    started_at TIMESTAMPTZ,

    completed_at TIMESTAMPTZ,

    CONSTRAINT valid_deployment_name
        CHECK (length(trim(deployment_name)) BETWEEN 3 AND 150),

    CONSTRAINT valid_requester
        CHECK (length(trim(requested_by)) BETWEEN 2 AND 150),

    CONSTRAINT valid_terraform_version
        CHECK (
            terraform_version IS NULL
            OR terraform_version ~ '^[0-9]+\.[0-9]+\.[0-9]+'
        ),

    CONSTRAINT valid_deployment_timing
        CHECK (
            completed_at IS NULL
            OR started_at IS NULL
            OR completed_at >= started_at
        )
);

CREATE INDEX IF NOT EXISTS idx_deployments_environment
    ON deployments(environment_id);

CREATE INDEX IF NOT EXISTS idx_deployments_status
    ON deployments(deployment_status);

CREATE INDEX IF NOT EXISTS idx_deployments_created
    ON deployments(created_at DESC);

-- ---------------------------------------------------------------------------
-- 5. ANSIBLE CONFIGURATION EXECUTION
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS ansible_executions (
    execution_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id)
        ON DELETE CASCADE,

    playbook_name VARCHAR(150) NOT NULL,

    ansible_version VARCHAR(30),

    execution_status automation_status NOT NULL DEFAULT 'pending',

    target_host_count INTEGER NOT NULL DEFAULT 1,

    successful_host_count INTEGER NOT NULL DEFAULT 0,

    failed_host_count INTEGER NOT NULL DEFAULT 0,

    execution_output TEXT,

    error_message TEXT,

    started_at TIMESTAMPTZ,

    completed_at TIMESTAMPTZ,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_host_counts
        CHECK (
            target_host_count >= 0
            AND successful_host_count >= 0
            AND failed_host_count >= 0
            AND successful_host_count + failed_host_count
                <= target_host_count
        ),

    CONSTRAINT valid_ansible_timing
        CHECK (
            completed_at IS NULL
            OR started_at IS NULL
            OR completed_at >= started_at
        )
);

CREATE INDEX IF NOT EXISTS idx_ansible_deployment
    ON ansible_executions(deployment_id);

CREATE INDEX IF NOT EXISTS idx_ansible_status
    ON ansible_executions(execution_status);

-- ---------------------------------------------------------------------------
-- 6. INFRASTRUCTURE AUDIT LOG
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS infrastructure_audit (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT
        REFERENCES deployments(deployment_id)
        ON DELETE SET NULL,

    action VARCHAR(100) NOT NULL,

    performed_by VARCHAR(150) NOT NULL,

    previous_status TEXT,

    new_status TEXT,

    event_details JSONB NOT NULL DEFAULT '{}'::JSONB,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_audit_deployment
    ON infrastructure_audit(deployment_id);

CREATE INDEX IF NOT EXISTS idx_audit_created
    ON infrastructure_audit(created_at DESC);

CREATE INDEX IF NOT EXISTS idx_audit_details
    ON infrastructure_audit USING GIN(event_details);

-- ---------------------------------------------------------------------------
-- 7. AUTOMATIC UPDATED_AT HANDLER
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION update_modified_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := CURRENT_TIMESTAMP;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_environment_updated
ON environments;

CREATE TRIGGER trg_environment_updated
BEFORE UPDATE ON environments
FOR EACH ROW
EXECUTE FUNCTION update_modified_timestamp();

-- ---------------------------------------------------------------------------
-- 8. AUDIT STATUS CHANGES
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION audit_deployment_changes()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN

        INSERT INTO infrastructure_audit (
            deployment_id,
            action,
            performed_by,
            new_status,
            event_details
        )
        VALUES (
            NEW.deployment_id,
            'DEPLOYMENT_CREATED',
            NEW.requested_by,
            NEW.deployment_status::TEXT,
            jsonb_build_object(
                'deployment_name', NEW.deployment_name,
                'region', NEW.infrastructure_region
            )
        );

    ELSIF OLD.deployment_status IS DISTINCT FROM NEW.deployment_status THEN

        INSERT INTO infrastructure_audit (
            deployment_id,
            action,
            performed_by,
            previous_status,
            new_status,
            event_details
        )
        VALUES (
            NEW.deployment_id,
            'DEPLOYMENT_STATUS_CHANGED',
            NEW.requested_by,
            OLD.deployment_status::TEXT,
            NEW.deployment_status::TEXT,
            jsonb_build_object(
                'deployment_name', NEW.deployment_name
            )
        );

    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_deployment_audit
ON deployments;

CREATE TRIGGER trg_deployment_audit
AFTER INSERT OR UPDATE OF deployment_status
ON deployments
FOR EACH ROW
EXECUTE FUNCTION audit_deployment_changes();

-- ---------------------------------------------------------------------------
-- 9. CREATE DEPLOYMENT FUNCTION
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION create_deployment(
    p_name VARCHAR(150),
    p_environment deployment_environment,
    p_module_name VARCHAR(150),
    p_module_version VARCHAR(50),
    p_region VARCHAR(100),
    p_requester VARCHAR(150)
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_environment_id BIGINT;
    v_module_id BIGINT;
    v_deployment_id BIGINT;
BEGIN
    IF p_name IS NULL OR length(trim(p_name)) < 3 THEN
        RAISE EXCEPTION 'Deployment name must contain at least 3 characters.';
    END IF;

    IF p_requester IS NULL OR length(trim(p_requester)) < 2 THEN
        RAISE EXCEPTION 'Requester is required.';
    END IF;

    IF p_region IS NULL OR p_region !~ '^[a-zA-Z0-9-]{2,100}$' THEN
        RAISE EXCEPTION 'Invalid cloud region.';
    END IF;

    SELECT environment_id
    INTO v_environment_id
    FROM environments
    WHERE environment_name = p_environment
      AND is_active = TRUE;

    IF v_environment_id IS NULL THEN
        RAISE EXCEPTION 'Environment is missing or inactive.';
    END IF;

    SELECT module_id
    INTO v_module_id
    FROM terraform_modules
    WHERE module_name = p_module_name
      AND module_version = p_module_version
      AND is_active = TRUE;

    IF v_module_id IS NULL THEN
        RAISE EXCEPTION 'Terraform module is missing or inactive.';
    END IF;

    INSERT INTO deployments (
        deployment_name,
        environment_id,
        module_id,
        infrastructure_region,
        requested_by
    )
    VALUES (
        trim(p_name),
        v_environment_id,
        v_module_id,
        p_region,
        trim(p_requester)
    )
    RETURNING deployment_id INTO v_deployment_id;

    RETURN v_deployment_id;
END;
$$;

-- ---------------------------------------------------------------------------
-- 10. CONTROLLED DEPLOYMENT STATUS TRANSITIONS
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION transition_deployment(
    p_deployment_id BIGINT,
    p_new_status deployment_status,
    p_performed_by VARCHAR(150),
    p_public_ip INET DEFAULT NULL,
    p_resource_id VARCHAR(255) DEFAULT NULL,
    p_error TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_old_status deployment_status;
    v_allowed BOOLEAN := FALSE;
BEGIN
    SELECT deployment_status
    INTO v_old_status
    FROM deployments
    WHERE deployment_id = p_deployment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deployment % does not exist.', p_deployment_id;
    END IF;

    IF p_performed_by IS NULL OR length(trim(p_performed_by)) < 2 THEN
        RAISE EXCEPTION 'A valid operator is required.';
    END IF;

    v_allowed := CASE v_old_status
        WHEN 'pending' THEN
            p_new_status IN ('planning', 'failed')
        WHEN 'planning' THEN
            p_new_status IN ('planned', 'failed')
        WHEN 'planned' THEN
            p_new_status IN ('deploying', 'failed')
        WHEN 'deploying' THEN
            p_new_status IN ('deployed', 'failed')
        WHEN 'deployed' THEN
            p_new_status IN ('configuring', 'destroyed', 'failed')
        WHEN 'configuring' THEN
            p_new_status IN ('configured', 'failed')
        WHEN 'configured' THEN
            p_new_status IN ('configuring', 'destroyed', 'failed')
        WHEN 'failed' THEN
            p_new_status IN ('planning', 'destroyed')
        WHEN 'destroyed' THEN
            FALSE
        ELSE FALSE
    END;

    IF NOT v_allowed THEN
        RAISE EXCEPTION
            'Invalid transition from % to %.',
            v_old_status,
            p_new_status;
    END IF;

    UPDATE deployments
    SET
        deployment_status = p_new_status,
        public_ip = COALESCE(p_public_ip, public_ip),
        infrastructure_resource_id =
            COALESCE(p_resource_id, infrastructure_resource_id),
        error_message = p_error,
        started_at = CASE
            WHEN p_new_status = 'planning'
                AND started_at IS NULL
            THEN CURRENT_TIMESTAMP
            ELSE started_at
        END,
        completed_at = CASE
            WHEN p_new_status IN ('configured', 'destroyed', 'failed')
            THEN CURRENT_TIMESTAMP
            ELSE NULL
        END,
        requested_by = trim(p_performed_by)
    WHERE deployment_id = p_deployment_id;
END;
$$;

-- ---------------------------------------------------------------------------
-- 11. ANSIBLE EXECUTION REGISTRATION
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION register_ansible_execution(
    p_deployment_id BIGINT,
    p_playbook_name VARCHAR(150),
    p_target_count INTEGER
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_execution_id BIGINT;
BEGIN
    IF p_playbook_name IS NULL OR length(trim(p_playbook_name)) = 0 THEN
        RAISE EXCEPTION 'Playbook name is required.';
    END IF;

    IF p_target_count < 1 THEN
        RAISE EXCEPTION 'At least one target host is required.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM deployments
        WHERE deployment_id = p_deployment_id
          AND deployment_status IN ('deployed', 'configured', 'configuring')
    ) THEN
        RAISE EXCEPTION
            'Ansible execution requires a deployed infrastructure environment.';
    END IF;

    INSERT INTO ansible_executions (
        deployment_id,
        playbook_name,
        target_host_count,
        execution_status,
        started_at
    )
    VALUES (
        p_deployment_id,
        trim(p_playbook_name),
        p_target_count,
        'running',
        CURRENT_TIMESTAMP
    )
    RETURNING execution_id INTO v_execution_id;

    RETURN v_execution_id;
END;
$$;

-- ---------------------------------------------------------------------------
-- 12. ANSIBLE EXECUTION COMPLETION
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION complete_ansible_execution(
    p_execution_id BIGINT,
    p_success_count INTEGER,
    p_failure_count INTEGER,
    p_output TEXT DEFAULT NULL,
    p_error TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_target_count INTEGER;
    v_status automation_status;
BEGIN
    SELECT target_host_count
    INTO v_target_count
    FROM ansible_executions
    WHERE execution_id = p_execution_id
      AND execution_status = 'running'
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Running Ansible execution not found.';
    END IF;

    IF p_success_count < 0 OR p_failure_count < 0
       OR p_success_count + p_failure_count > v_target_count THEN
        RAISE EXCEPTION 'Invalid execution host counts.';
    END IF;

    v_status := CASE
        WHEN p_failure_count = 0
             AND p_success_count = v_target_count
        THEN 'successful'::automation_status
        ELSE 'failed'::automation_status
    END;

    UPDATE ansible_executions
    SET
        successful_host_count = p_success_count,
        failed_host_count = p_failure_count,
        execution_status = v_status,
        execution_output = p_output,
        error_message = p_error,
        completed_at = CURRENT_TIMESTAMP
    WHERE execution_id = p_execution_id;
END;
$$;

-- ---------------------------------------------------------------------------
-- 13. DASHBOARD VIEW
-- ---------------------------------------------------------------------------

CREATE OR REPLACE VIEW infrastructure_dashboard AS
SELECT
    d.deployment_id,
    d.deployment_name,
    e.environment_name,
    e.cloud_provider,
    d.infrastructure_region,
    tm.module_name,
    tm.module_version,
    d.deployment_status,
    d.infrastructure_resource_id,
    d.public_ip,
    d.requested_by,
    d.created_at,
    d.started_at,
    d.completed_at,
    COUNT(a.execution_id) AS ansible_execution_count,
    COUNT(a.execution_id) FILTER (
        WHERE a.execution_status = 'successful'
    ) AS successful_configuration_runs,
    COUNT(a.execution_id) FILTER (
        WHERE a.execution_status = 'failed'
    ) AS failed_configuration_runs
FROM deployments d
JOIN environments e
    ON e.environment_id = d.environment_id
JOIN terraform_modules tm
    ON tm.module_id = d.module_id
LEFT JOIN ansible_executions a
    ON a.deployment_id = d.deployment_id
GROUP BY
    d.deployment_id,
    e.environment_name,
    e.cloud_provider,
    tm.module_name,
    tm.module_version;

-- ---------------------------------------------------------------------------
-- 14. SEED ENVIRONMENTS
-- ---------------------------------------------------------------------------

INSERT INTO environments (
    environment_name,
    cloud_provider,
    cloud_region,
    infrastructure_description
)
VALUES
    ('development', 'AWS', 'ap-south-1', 'Development infrastructure'),
    ('staging', 'AWS', 'ap-south-1', 'Staging infrastructure'),
    ('production', 'AWS', 'ap-south-1', 'Production infrastructure')
ON CONFLICT (environment_name) DO NOTHING;

-- ---------------------------------------------------------------------------
-- 15. SEED TERRAFORM MODULES
-- ---------------------------------------------------------------------------

INSERT INTO terraform_modules (
    module_name,
    module_version,
    module_source,
    cloud_provider,
    description
)
VALUES
    (
        'network',
        '1.0.0',
        './modules/network',
        'AWS',
        'Reusable VPC, subnet and routing module.'
    ),
    (
        'compute',
        '1.0.0',
        './modules/compute',
        'AWS',
        'Reusable EC2 compute and security module.'
    )
ON CONFLICT (module_name, module_version) DO NOTHING;

COMMIT;

-- ---------------------------------------------------------------------------
-- 16. OPERATIONAL QUERIES
-- ---------------------------------------------------------------------------

-- List environments.
SELECT *
FROM infrastructure.environments
ORDER BY environment_id;

-- List Terraform modules.
SELECT *
FROM infrastructure.terraform_modules
ORDER BY module_name, module_version;

-- View infrastructure deployment dashboard.
SELECT *
FROM infrastructure.infrastructure_dashboard
ORDER BY created_at DESC;

-- View recent audit events.
SELECT *
FROM infrastructure.infrastructure_audit
ORDER BY created_at DESC
LIMIT 50;

-- Example deployment registration:
--
-- SELECT infrastructure.create_deployment(
--     'development-server-001',
--     'development',
--     'compute',
--     '1.0.0',
--     'ap-south-1',
--     'deployment-operator'
-- );
--
-- Deployment transitions:
--
-- SELECT infrastructure.transition_deployment(
--     1, 'planning', 'deployment-operator'
-- );
--
-- SELECT infrastructure.transition_deployment(
--     1, 'planned', 'deployment-operator'
-- );
--
-- SELECT infrastructure.transition_deployment(
--     1, 'deploying', 'deployment-operator'
-- );
--
-- SELECT infrastructure.transition_deployment(
--     1, 'deployed', 'deployment-operator',
--     '203.0.113.20'::INET,
--     'i-example123'
-- );
--
-- Ansible execution:
--
-- SELECT infrastructure.register_ansible_execution(
--     1, 'playbook.yml', 1
-- );
--
-- SELECT infrastructure.complete_ansible_execution(
--     1, 1, 0, 'Nginx configured successfully.'
-- );
