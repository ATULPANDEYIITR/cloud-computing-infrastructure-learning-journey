-- ============================================================
-- INFRASTRUCTURE AS CODE FUNDAMENTALS
-- PostgreSQL 15+
--
-- Declarative configuration
-- Desired and actual infrastructure state
-- Imperative execution records
-- Version control
-- Change planning
-- Drift detection
-- Approval governance
-- Infrastructure policies
-- Transactional execution
-- Audit and reporting
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS iac;

SET search_path TO iac, public;


-- ============================================================
-- 1. DOMAIN TYPES
-- ============================================================

CREATE TYPE environment_type AS ENUM (
    'development',
    'staging',
    'production'
);

CREATE TYPE resource_type AS ENUM (
    'network',
    'server',
    'database',
    'storage'
);

CREATE TYPE operation_type AS ENUM (
    'create',
    'update',
    'delete',
    'no_change'
);

CREATE TYPE execution_status AS ENUM (
    'planned',
    'approved',
    'applying',
    'applied',
    'failed',
    'rejected'
);

CREATE TYPE approval_status AS ENUM (
    'pending',
    'approved',
    'rejected',
    'revoked'
);


-- ============================================================
-- 2. ORGANIZATIONS AND USERS
-- ============================================================

CREATE TABLE organizations (
    organization_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    organization_name VARCHAR(150) NOT NULL UNIQUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);


CREATE TABLE users (
    user_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    organization_id BIGINT NOT NULL
        REFERENCES organizations(organization_id),
    username VARCHAR(80) NOT NULL,
    email VARCHAR(254) NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (organization_id, username),
    UNIQUE (organization_id, email)
);


CREATE TABLE user_roles (
    user_id BIGINT NOT NULL REFERENCES users(user_id),
    role_name VARCHAR(40) NOT NULL CHECK (
        role_name IN (
            'developer',
            'platform_engineer',
            'security_reviewer',
            'administrator',
            'auditor'
        )
    ),

    PRIMARY KEY (user_id, role_name)
);


-- ============================================================
-- 3. REPOSITORIES
-- ============================================================

CREATE TABLE repositories (
    repository_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    organization_id BIGINT NOT NULL
        REFERENCES organizations(organization_id),

    repository_name VARCHAR(120) NOT NULL,

    default_branch VARCHAR(120) NOT NULL DEFAULT 'main',

    description TEXT,

    is_active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (organization_id, repository_name)
);


-- ============================================================
-- 4. CONFIGURATION VERSIONS
-- ============================================================

CREATE TABLE configurations (
    configuration_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id),

    environment environment_type NOT NULL,

    version VARCHAR(30) NOT NULL CHECK (
        version ~ '^[0-9]+\.[0-9]+\.[0-9]+$'
    ),

    branch_name VARCHAR(120) NOT NULL,

    commit_hash CHAR(64) NOT NULL CHECK (
        commit_hash ~ '^[0-9a-f]{64}$'
    ),

    configuration_hash CHAR(64) NOT NULL CHECK (
        configuration_hash ~ '^[0-9a-f]{64}$'
    ),

    configuration_document JSONB NOT NULL CHECK (
        jsonb_typeof(configuration_document) = 'object'
    ),

    created_by BIGINT NOT NULL REFERENCES users(user_id),

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (
        repository_id,
        environment,
        version
    )
);


CREATE INDEX idx_configurations_repository
ON configurations(repository_id, created_at DESC);

CREATE INDEX idx_configurations_environment
ON configurations(environment, repository_id);

CREATE INDEX idx_configuration_document
ON configurations USING GIN(configuration_document);


-- ============================================================
-- 5. INFRASTRUCTURE RESOURCES
-- ============================================================

CREATE TABLE infrastructure_resources (
    resource_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id),

    environment environment_type NOT NULL,

    logical_name VARCHAR(100) NOT NULL,

    resource_type resource_type NOT NULL,

    provider_resource_id VARCHAR(200),

    actual_properties JSONB NOT NULL DEFAULT '{}'::jsonb,

    is_active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (
        repository_id,
        environment,
        logical_name
    ),

    CHECK (
        jsonb_typeof(actual_properties) = 'object'
    )
);


CREATE INDEX idx_resources_environment
ON infrastructure_resources(
    repository_id,
    environment,
    is_active
);


CREATE INDEX idx_resources_properties
ON infrastructure_resources USING GIN(actual_properties);


-- ============================================================
-- 6. CONFIGURATION RESOURCE SPECIFICATIONS
-- ============================================================

CREATE TABLE configuration_resources (
    configuration_resource_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    configuration_id BIGINT NOT NULL
        REFERENCES configurations(configuration_id),

    logical_name VARCHAR(100) NOT NULL,

    resource_type resource_type NOT NULL,

    desired_properties JSONB NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (configuration_id, logical_name),

    CHECK (
        jsonb_typeof(desired_properties) = 'object'
    )
);


CREATE INDEX idx_configuration_resources
ON configuration_resources(configuration_id, logical_name);


-- ============================================================
-- 7. RESOURCE DEPENDENCIES
-- ============================================================

CREATE TABLE resource_dependencies (
    configuration_resource_id BIGINT NOT NULL
        REFERENCES configuration_resources(configuration_resource_id)
        ON DELETE CASCADE,

    depends_on_resource_id BIGINT NOT NULL
        REFERENCES configuration_resources(configuration_resource_id)
        ON DELETE CASCADE,

    PRIMARY KEY (
        configuration_resource_id,
        depends_on_resource_id
    ),

    CHECK (
        configuration_resource_id <> depends_on_resource_id
    )
);


-- ============================================================
-- 8. INFRASTRUCTURE RUNS
-- ============================================================

CREATE TABLE infrastructure_runs (
    run_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    configuration_id BIGINT NOT NULL
        REFERENCES configurations(configuration_id),

    initiated_by BIGINT NOT NULL REFERENCES users(user_id),

    status execution_status NOT NULL DEFAULT 'planned',

    plan_hash CHAR(64),

    started_at TIMESTAMPTZ,

    completed_at TIMESTAMPTZ,

    error_message TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (
        completed_at IS NULL OR
        started_at IS NULL OR
        completed_at >= started_at
    )
);


CREATE INDEX idx_runs_configuration
ON infrastructure_runs(configuration_id, created_at DESC);

CREATE INDEX idx_runs_status
ON infrastructure_runs(status, created_at DESC);


-- ============================================================
-- 9. CHANGE PLANS
-- ============================================================

CREATE TABLE infrastructure_changes (
    change_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    run_id BIGINT NOT NULL
        REFERENCES infrastructure_runs(run_id)
        ON DELETE CASCADE,

    logical_name VARCHAR(100) NOT NULL,

    operation operation_type NOT NULL,

    before_state JSONB,

    after_state JSONB,

    execution_order INTEGER NOT NULL DEFAULT 0,

    is_destructive BOOLEAN GENERATED ALWAYS AS (
        operation = 'delete'
    ) STORED,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (run_id, logical_name),

    CHECK (
        before_state IS NULL OR
        jsonb_typeof(before_state) = 'object'
    ),

    CHECK (
        after_state IS NULL OR
        jsonb_typeof(after_state) = 'object'
    )
);


CREATE INDEX idx_changes_run
ON infrastructure_changes(run_id, execution_order);


CREATE INDEX idx_changes_destructive
ON infrastructure_changes(run_id)
WHERE operation = 'delete';


-- ============================================================
-- 10. APPROVAL WORKFLOW
-- ============================================================

CREATE TABLE approval_requests (
    approval_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    run_id BIGINT NOT NULL
        REFERENCES infrastructure_runs(run_id)
        ON DELETE CASCADE,

    reviewer_id BIGINT NOT NULL
        REFERENCES users(user_id),

    status approval_status NOT NULL DEFAULT 'pending',

    comments TEXT,

    requested_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    decided_at TIMESTAMPTZ,

    UNIQUE (run_id, reviewer_id),

    CHECK (
        decided_at IS NULL OR decided_at >= requested_at
    )
);


CREATE INDEX idx_approval_run
ON approval_requests(run_id, status);


-- ============================================================
-- 11. INFRASTRUCTURE GOVERNANCE POLICIES
-- ============================================================

CREATE TABLE governance_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id),

    environment environment_type NOT NULL,

    minimum_approvals INTEGER NOT NULL DEFAULT 1 CHECK (
        minimum_approvals >= 0
    ),

    require_encryption BOOLEAN NOT NULL DEFAULT TRUE,

    require_private_database BOOLEAN NOT NULL DEFAULT TRUE,

    require_private_storage BOOLEAN NOT NULL DEFAULT TRUE,

    prohibit_deletions BOOLEAN NOT NULL DEFAULT FALSE,

    require_version_control BOOLEAN NOT NULL DEFAULT TRUE,

    is_active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (repository_id, environment)
);


-- ============================================================
-- 12. AUDIT LOG
-- ============================================================

CREATE TABLE infrastructure_audit (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    run_id BIGINT REFERENCES infrastructure_runs(run_id),

    actor_id BIGINT REFERENCES users(user_id),

    event_type VARCHAR(80) NOT NULL,

    event_details JSONB NOT NULL DEFAULT '{}'::jsonb,

    occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);


CREATE INDEX idx_audit_run
ON infrastructure_audit(run_id, occurred_at DESC);


-- ============================================================
-- 13. CONFIGURATION RESOURCE VALIDATION
-- ============================================================

CREATE OR REPLACE FUNCTION validate_resource_specification()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    resource_id_value BIGINT;
    referenced_type resource_type;
    cpu_value INTEGER;
    memory_value INTEGER;
BEGIN

    IF NEW.resource_type = 'server' THEN

        IF NOT (
            NEW.desired_properties ? 'cpu'
            AND NEW.desired_properties ? 'memory_gb'
            AND NEW.desired_properties ? 'network_id'
        ) THEN
            RAISE EXCEPTION
                'Server requires cpu, memory_gb and network_id';
        END IF;

        BEGIN
            cpu_value :=
                (NEW.desired_properties ->> 'cpu')::INTEGER;

            memory_value :=
                (NEW.desired_properties ->> 'memory_gb')::INTEGER;
        EXCEPTION
            WHEN invalid_text_representation OR numeric_value_out_of_range THEN
                RAISE EXCEPTION 'Invalid server resource dimensions';
        END;

        IF cpu_value < 1 OR cpu_value > 128 THEN
            RAISE EXCEPTION 'Server CPU outside permitted range';
        END IF;

        IF memory_value < 1 OR memory_value > 2048 THEN
            RAISE EXCEPTION 'Server memory outside permitted range';
        END IF;

        SELECT cr.configuration_resource_id
        INTO resource_id_value
        FROM configuration_resources cr
        WHERE cr.configuration_id = NEW.configuration_id
          AND cr.logical_name =
              NEW.desired_properties ->> 'network_id'
          AND cr.resource_type = 'network';

        IF resource_id_value IS NULL THEN
            RAISE EXCEPTION
                'Server references an unavailable network resource';
        END IF;

    END IF;

    IF NEW.resource_type = 'database' THEN

        IF COALESCE(
            NEW.desired_properties ->> 'public_access',
            'false'
        ) = 'true' THEN
            RAISE EXCEPTION 'Public database access prohibited';
        END IF;

    END IF;

    IF NEW.resource_type = 'storage' THEN

        IF NEW.desired_properties ->> 'encryption' <> 'true' THEN
            RAISE EXCEPTION 'Storage encryption is mandatory';
        END IF;

        IF COALESCE(
            NEW.desired_properties ->> 'public_access',
            'false'
        ) = 'true' THEN
            RAISE EXCEPTION 'Public storage access prohibited';
        END IF;

    END IF;

    RETURN NEW;
END;
$$;


CREATE TRIGGER trg_validate_resource_specification
BEFORE INSERT OR UPDATE
ON configuration_resources
FOR EACH ROW
EXECUTE FUNCTION validate_resource_specification();


-- ============================================================
-- 14. IMMUTABLE CONFIGURATION VERSION PROTECTION
-- ============================================================

CREATE OR REPLACE FUNCTION prevent_configuration_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION
        'Configuration versions are immutable; create a new version';
END;
$$;


CREATE TRIGGER trg_configuration_immutable
BEFORE UPDATE OR DELETE
ON configurations
FOR EACH ROW
EXECUTE FUNCTION prevent_configuration_mutation();


-- ============================================================
-- 15. RUN STATE TRANSITION VALIDATION
-- ============================================================

CREATE OR REPLACE FUNCTION validate_run_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN

    IF OLD.status = 'applied' AND NEW.status <> 'applied' THEN
        RAISE EXCEPTION 'Applied runs cannot be reopened';
    END IF;

    IF OLD.status = 'failed' AND NEW.status <> 'failed' THEN
        RAISE EXCEPTION 'Failed runs are immutable';
    END IF;

    IF OLD.status = 'rejected' AND NEW.status <> 'rejected' THEN
        RAISE EXCEPTION 'Rejected runs cannot be reopened';
    END IF;

    IF OLD.status = 'applying'
       AND NEW.status NOT IN ('applied', 'failed') THEN
        RAISE EXCEPTION 'Invalid transition from applying';
    END IF;

    IF NEW.status = 'applying'
       AND OLD.status NOT IN ('approved', 'planned') THEN
        RAISE EXCEPTION 'Run must be planned or approved';
    END IF;

    IF NEW.status = 'applied' THEN
        NEW.completed_at := NOW();
    END IF;

    RETURN NEW;
END;
$$;


CREATE TRIGGER trg_validate_run_transition
BEFORE UPDATE OF status
ON infrastructure_runs
FOR EACH ROW
EXECUTE FUNCTION validate_run_transition();


-- ============================================================
-- 16. CHANGE PLAN GENERATION
-- ============================================================

CREATE OR REPLACE FUNCTION generate_infrastructure_plan(
    p_run_id BIGINT
)
RETURNS TABLE (
    resource_name VARCHAR,
    planned_operation operation_type
)
LANGUAGE plpgsql
AS $$
DECLARE
    configuration_id_value BIGINT;
    repository_id_value BIGINT;
    environment_value environment_type;
BEGIN

    SELECT
        r.configuration_id,
        c.repository_id,
        c.environment
    INTO
        configuration_id_value,
        repository_id_value,
        environment_value
    FROM infrastructure_runs r
    JOIN configurations c
      ON c.configuration_id = r.configuration_id
    WHERE r.run_id = p_run_id;

    IF configuration_id_value IS NULL THEN
        RAISE EXCEPTION 'Unknown infrastructure run';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM infrastructure_changes
        WHERE run_id = p_run_id
    ) THEN
        RAISE EXCEPTION 'A change plan already exists for this run';
    END IF;

    -- Create and update desired resources.
    INSERT INTO infrastructure_changes (
        run_id,
        logical_name,
        operation,
        before_state,
        after_state,
        execution_order
    )
    SELECT
        p_run_id,
        desired.logical_name,

        CASE
            WHEN actual.resource_id IS NULL THEN 'create'::operation_type
            WHEN (
                actual.resource_type <> desired.resource_type
                OR actual.actual_properties <>
                    desired.desired_properties
            ) THEN 'update'::operation_type
            ELSE 'no_change'::operation_type
        END,

        actual.actual_properties,

        jsonb_build_object(
            'type', desired.resource_type,
            'properties', desired.desired_properties
        ),

        CASE desired.resource_type
            WHEN 'network' THEN 10
            WHEN 'database' THEN 20
            WHEN 'storage' THEN 20
            WHEN 'server' THEN 30
        END

    FROM configuration_resources desired

    LEFT JOIN infrastructure_resources actual
      ON actual.repository_id = repository_id_value
     AND actual.environment = environment_value
     AND actual.logical_name = desired.logical_name
     AND actual.is_active = TRUE

    WHERE desired.configuration_id = configuration_id_value;

    -- Resources absent from desired configuration are deletions.
    INSERT INTO infrastructure_changes (
        run_id,
        logical_name,
        operation,
        before_state,
        after_state,
        execution_order
    )
    SELECT
        p_run_id,
        actual.logical_name,
        'delete',
        jsonb_build_object(
            'type', actual.resource_type,
            'properties', actual.actual_properties
        ),
        NULL,
        100

    FROM infrastructure_resources actual

    WHERE actual.repository_id = repository_id_value
      AND actual.environment = environment_value
      AND actual.is_active = TRUE

      AND NOT EXISTS (
          SELECT 1
          FROM configuration_resources desired
          WHERE desired.configuration_id = configuration_id_value
            AND desired.logical_name = actual.logical_name
      );

    RETURN QUERY
    SELECT
        c.logical_name,
        c.operation
    FROM infrastructure_changes c
    WHERE c.run_id = p_run_id
    ORDER BY c.execution_order, c.logical_name;
END;
$$;


-- ============================================================
-- 17. MERGE ELIGIBILITY / EXECUTION ELIGIBILITY
-- ============================================================

CREATE OR REPLACE VIEW infrastructure_run_eligibility AS

SELECT
    r.run_id,
    c.repository_id,
    c.environment,
    r.status,

    gp.minimum_approvals,

    COUNT(DISTINCT CASE
        WHEN a.status = 'approved'
             AND u.is_active
             AND (
                 EXISTS (
                     SELECT 1
                     FROM user_roles ur
                     WHERE ur.user_id = u.user_id
                       AND ur.role_name = 'security_reviewer'
                 )
                 OR EXISTS (
                     SELECT 1
                     FROM user_roles ur
                     WHERE ur.user_id = u.user_id
                       AND ur.role_name = 'platform_engineer'
                 )
             )
        THEN a.reviewer_id
    END) AS valid_approvals,

    COUNT(DISTINCT ch.change_id) FILTER (
        WHERE ch.operation = 'delete'
    ) AS deletion_count,

    CASE
        WHEN gp.policy_id IS NULL THEN FALSE
        WHEN r.status NOT IN ('planned', 'approved') THEN FALSE
        WHEN COUNT(DISTINCT CASE
            WHEN a.status = 'approved'
                 AND u.is_active
                 AND (
                     EXISTS (
                         SELECT 1
                         FROM user_roles ur
                         WHERE ur.user_id = u.user_id
                           AND ur.role_name IN (
                               'security_reviewer',
                               'platform_engineer'
                           )
                     )
                 )
            THEN a.reviewer_id
        END) < gp.minimum_approvals THEN FALSE
        WHEN (
            gp.prohibit_deletions
            AND COUNT(DISTINCT ch.change_id) FILTER (
                WHERE ch.operation = 'delete'
            ) > 0
        ) THEN FALSE
        ELSE TRUE
    END AS eligible

FROM infrastructure_runs r

JOIN configurations c
  ON c.configuration_id = r.configuration_id

LEFT JOIN governance_policies gp
  ON gp.repository_id = c.repository_id
 AND gp.environment = c.environment
 AND gp.is_active = TRUE

LEFT JOIN approval_requests a
  ON a.run_id = r.run_id

LEFT JOIN users u
  ON u.user_id = a.reviewer_id

LEFT JOIN infrastructure_changes ch
  ON ch.run_id = r.run_id

GROUP BY
    r.run_id,
    c.repository_id,
    c.environment,
    r.status,
    gp.policy_id,
    gp.minimum_approvals,
    gp.prohibit_deletions;


-- ============================================================
-- 18. TRANSACTIONAL INFRASTRUCTURE EXECUTION
-- ============================================================

CREATE OR REPLACE PROCEDURE apply_infrastructure_run(
    p_run_id BIGINT,
    p_actor_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    run_record RECORD;
    change_record RECORD;
    target_resource_id BIGINT;
    current_resource_id BIGINT;
BEGIN

    -- Serialize execution of the same run.
    SELECT
        r.run_id,
        r.configuration_id,
        r.status,
        c.repository_id,
        c.environment
    INTO run_record
    FROM infrastructure_runs r
    JOIN configurations c
      ON c.configuration_id = r.configuration_id
    WHERE r.run_id = p_run_id
    FOR UPDATE OF r;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Infrastructure run not found';
    END IF;

    IF run_record.status NOT IN ('planned', 'approved') THEN
        RAISE EXCEPTION 'Run is not executable';
    END IF;

    -- Check approval and policy eligibility.
    IF NOT EXISTS (
        SELECT 1
        FROM infrastructure_run_eligibility
        WHERE run_id = p_run_id
          AND eligible = TRUE
    ) THEN
        RAISE EXCEPTION 'Governance requirements not satisfied';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM users
        WHERE user_id = p_actor_id
          AND is_active = TRUE
    ) THEN
        RAISE EXCEPTION 'Execution actor is inactive or unavailable';
    END IF;

    UPDATE infrastructure_runs
    SET
        status = 'applying',
        started_at = NOW()
    WHERE run_id = p_run_id;

    FOR change_record IN
        SELECT *
        FROM infrastructure_changes
        WHERE run_id = p_run_id
        ORDER BY execution_order, logical_name
    LOOP

        SELECT resource_id
        INTO current_resource_id
        FROM infrastructure_resources
        WHERE repository_id = run_record.repository_id
          AND environment = run_record.environment
          AND logical_name = change_record.logical_name
        FOR UPDATE;

        IF change_record.operation = 'create' THEN

            INSERT INTO infrastructure_resources (
                repository_id,
                environment,
                logical_name,
                resource_type,
                actual_properties
            )
            SELECT
                run_record.repository_id,
                run_record.environment,
                cr.logical_name,
                cr.resource_type,
                cr.desired_properties
            FROM configuration_resources cr
            WHERE cr.configuration_id = run_record.configuration_id
              AND cr.logical_name = change_record.logical_name
            RETURNING resource_id INTO target_resource_id;

        ELSIF change_record.operation = 'update' THEN

            UPDATE infrastructure_resources ir
            SET
                resource_type = cr.resource_type,
                actual_properties = cr.desired_properties,
                updated_at = NOW(),
                is_active = TRUE
            FROM configuration_resources cr
            WHERE cr.configuration_id = run_record.configuration_id
              AND cr.logical_name = change_record.logical_name
              AND ir.resource_id = current_resource_id;

            IF NOT FOUND THEN
                RAISE EXCEPTION
                    'Resource disappeared during update: %',
                    change_record.logical_name;
            END IF;

        ELSIF change_record.operation = 'delete' THEN

            UPDATE infrastructure_resources
            SET
                is_active = FALSE,
                updated_at = NOW()
            WHERE resource_id = current_resource_id;

            IF NOT FOUND THEN
                RAISE EXCEPTION
                    'Resource disappeared during deletion: %',
                    change_record.logical_name;
            END IF;

        END IF;

    END LOOP;

    UPDATE infrastructure_runs
    SET status = 'applied'
    WHERE run_id = p_run_id;

    INSERT INTO infrastructure_audit (
        run_id,
        actor_id,
        event_type,
        event_details
    )
    VALUES (
        p_run_id,
        p_actor_id,
        'INFRASTRUCTURE_APPLIED',
        jsonb_build_object(
            'environment', run_record.environment,
            'repository_id', run_record.repository_id
        )
    );

    -- PostgreSQL rolls back all changes if this procedure raises
    -- an exception inside the surrounding transaction.
END;
$$;


-- ============================================================
-- 19. DRIFT DETECTION VIEW
-- ============================================================

CREATE OR REPLACE VIEW infrastructure_drift AS

SELECT
    ir.repository_id,
    ir.environment,
    ir.logical_name,

    cr.resource_type AS desired_type,
    ir.resource_type AS actual_type,

    cr.desired_properties,
    ir.actual_properties,

    CASE
        WHEN ir.resource_id IS NULL THEN 'missing_resource'
        WHEN cr.configuration_resource_id IS NULL THEN 'orphan_resource'
        WHEN ir.resource_type <> cr.resource_type THEN 'type_drift'
        WHEN ir.actual_properties <> cr.desired_properties
            THEN 'property_drift'
        ELSE 'in_sync'
    END AS drift_status

FROM infrastructure_resources ir

FULL OUTER JOIN configuration_resources cr
  ON cr.logical_name = ir.logical_name

LEFT JOIN configurations c
  ON c.configuration_id = cr.configuration_id
 AND c.repository_id = ir.repository_id
 AND c.environment = ir.environment

WHERE
    ir.is_active = TRUE
    OR ir.resource_id IS NULL;


-- ============================================================
-- 20. REPORTING VIEWS
-- ============================================================

CREATE OR REPLACE VIEW infrastructure_environment_summary AS

SELECT
    repository_id,
    environment,
    COUNT(*) AS total_resources,
    COUNT(*) FILTER (
        WHERE resource_type = 'server'
    ) AS server_count,
    COUNT(*) FILTER (
        WHERE resource_type = 'database'
    ) AS database_count,
    COUNT(*) FILTER (
        WHERE resource_type = 'network'
    ) AS network_count,
    COUNT(*) FILTER (
        WHERE resource_type = 'storage'
    ) AS storage_count

FROM infrastructure_resources

WHERE is_active = TRUE

GROUP BY repository_id, environment;


CREATE OR REPLACE VIEW infrastructure_execution_summary AS

SELECT
    c.environment,
    r.status,
    COUNT(*) AS execution_count,
    AVG(
        EXTRACT(
            EPOCH FROM (r.completed_at - r.started_at)
        )
    ) AS average_duration_seconds

FROM infrastructure_runs r

JOIN configurations c
  ON c.configuration_id = r.configuration_id

GROUP BY c.environment, r.status;


-- ============================================================
-- 21. SAMPLE ORGANIZATION AND USERS
-- ============================================================

INSERT INTO organizations (
    organization_name
)
VALUES (
    'Example Platform Engineering'
);


INSERT INTO users (
    organization_id,
    username,
    email
)
SELECT
    organization_id,
    'platform_admin',
    'platform@example.org'
FROM organizations
WHERE organization_name = 'Example Platform Engineering';


INSERT INTO users (
    organization_id,
    username,
    email
)
SELECT
    organization_id,
    'security_reviewer',
    'security@example.org'
FROM organizations
WHERE organization_name = 'Example Platform Engineering';


INSERT INTO users (
    organization_id,
    username,
    email
)
SELECT
    organization_id,
    'infrastructure_developer',
    'developer@example.org'
FROM organizations
WHERE organization_name = 'Example Platform Engineering';


INSERT INTO user_roles (user_id, role_name)
SELECT user_id, 'administrator'
FROM users
WHERE username = 'platform_admin';

INSERT INTO user_roles (user_id, role_name)
SELECT user_id, 'platform_engineer'
FROM users
WHERE username = 'platform_admin';

INSERT INTO user_roles (user_id, role_name)
SELECT user_id, 'security_reviewer'
FROM users
WHERE username = 'security_reviewer';

INSERT INTO user_roles (user_id, role_name)
SELECT user_id, 'developer'
FROM users
WHERE username = 'infrastructure_developer';


-- ============================================================
-- 22. SAMPLE REPOSITORY
-- ============================================================

INSERT INTO repositories (
    organization_id,
    repository_name,
    default_branch,
    description
)
SELECT
    organization_id,
    'infrastructure-platform',
    'main',
    'Declarative infrastructure configuration repository'
FROM organizations
WHERE organization_name = 'Example Platform Engineering';


-- ============================================================
-- 23. SAMPLE VERSIONED CONFIGURATION
-- ============================================================

INSERT INTO configurations (
    repository_id,
    environment,
    version,
    branch_name,
    commit_hash,
    configuration_hash,
    configuration_document,
    created_by
)
SELECT
    r.repository_id,
    'development',
    '1.0.0',
    'main',
    repeat('a', 64),
    repeat('b', 64),
    '{
        "provider": "example-cloud",
        "region": "ap-south-1",
        "resources": [
            "main-network",
            "application-server",
            "application-database",
            "application-storage"
        ]
    }'::jsonb,
    u.user_id
FROM repositories r
JOIN users u
  ON u.username = 'infrastructure_developer'
WHERE r.repository_name = 'infrastructure-platform';


-- ============================================================
-- 24. SAMPLE RESOURCE SPECIFICATIONS
-- ============================================================

INSERT INTO configuration_resources (
    configuration_id,
    logical_name,
    resource_type,
    desired_properties
)
SELECT
    configuration_id,
    'main-network',
    'network',
    '{
        "cidr": "10.0.0.0/16",
        "region": "ap-south-1"
    }'::jsonb
FROM configurations
WHERE version = '1.0.0';


INSERT INTO configuration_resources (
    configuration_id,
    logical_name,
    resource_type,
    desired_properties
)
SELECT
    configuration_id,
    'application-database',
    'database',
    '{
        "engine": "postgresql",
        "version": "18",
        "storage_gb": 100,
        "public_access": false
    }'::jsonb
FROM configurations
WHERE version = '1.0.0';


INSERT INTO configuration_resources (
    configuration_id,
    logical_name,
    resource_type,
    desired_properties
)
SELECT
    configuration_id,
    'application-storage',
    'storage',
    '{
        "capacity_gb": 500,
        "encryption": true,
        "public_access": false
    }'::jsonb
FROM configurations
WHERE version = '1.0.0';


INSERT INTO configuration_resources (
    configuration_id,
    logical_name,
    resource_type,
    desired_properties
)
SELECT
    configuration_id,
    'application-server',
    'server',
    '{
        "cpu": 4,
        "memory_gb": 16,
        "network_id": "main-network"
    }'::jsonb
FROM configurations
WHERE version = '1.0.0';


-- ============================================================
-- 25. SAMPLE GOVERNANCE POLICY
-- ============================================================

INSERT INTO governance_policies (
    repository_id,
    environment,
    minimum_approvals,
    require_encryption,
    require_private_database,
    require_private_storage,
    prohibit_deletions
)
SELECT
    repository_id,
    'development',
    1,
    TRUE,
    TRUE,
    TRUE,
    FALSE
FROM repositories
WHERE repository_name = 'infrastructure-platform';


-- ============================================================
-- 26. SAMPLE ACTUAL INFRASTRUCTURE STATE
-- ============================================================

INSERT INTO infrastructure_resources (
    repository_id,
    environment,
    logical_name,
    resource_type,
    actual_properties
)
SELECT
    r.repository_id,
    'development',
    sample.logical_name,
    sample.resource_type,
    sample.properties
FROM repositories r

CROSS JOIN (
    VALUES
    (
        'main-network'::VARCHAR,
        'network'::resource_type,
        '{"cidr":"10.0.0.0/16","region":"ap-south-1"}'::jsonb
    ),
    (
        'application-server'::VARCHAR,
        'server'::resource_type,
        '{"cpu":2,"memory_gb":8,"network_id":"main-network"}'::jsonb
    ),
    (
        'application-database'::VARCHAR,
        'database'::resource_type,
        '{"engine":"postgresql","version":"18","storage_gb":100,"public_access":false}'::jsonb
    ),
    (
        'application-storage'::VARCHAR,
        'storage'::resource_type,
        '{"capacity_gb":500,"encryption":true,"public_access":false}'::jsonb
    )
) AS sample(logical_name, resource_type, properties)

WHERE r.repository_name = 'infrastructure-platform';


-- ============================================================
-- 27. SAMPLE INFRASTRUCTURE RUN
-- ============================================================

INSERT INTO infrastructure_runs (
    configuration_id,
    initiated_by,
    status
)
SELECT
    c.configuration_id,
    u.user_id,
    'planned'
FROM configurations c
JOIN users u
  ON u.username = 'infrastructure_developer'
WHERE c.version = '1.0.0';


-- ============================================================
-- 28. SAMPLE APPROVAL
-- ============================================================

INSERT INTO approval_requests (
    run_id,
    reviewer_id,
    status,
    comments,
    decided_at
)
SELECT
    r.run_id,
    u.user_id,
    'approved',
    'Development infrastructure specification reviewed.',
    NOW()
FROM infrastructure_runs r
JOIN configurations c
  ON c.configuration_id = r.configuration_id
JOIN users u
  ON u.username = 'security_reviewer'
WHERE c.version = '1.0.0';


COMMIT;


-- ============================================================
-- 29. GENERATE A CHANGE PLAN
-- ============================================================

SELECT *
FROM generate_infrastructure_plan(
    (
        SELECT run_id
        FROM infrastructure_runs
        ORDER BY run_id DESC
        LIMIT 1
    )
);


-- ============================================================
-- 30. CHANGE PLAN RETRIEVAL
-- ============================================================

SELECT
    run_id,
    logical_name,
    operation,
    before_state,
    after_state,
    execution_order,
    is_destructive
FROM infrastructure_changes
ORDER BY run_id, execution_order;


-- ============================================================
-- 31. APPROVAL AND ELIGIBILITY REPORT
-- ============================================================

SELECT
    run_id,
    environment,
    status,
    minimum_approvals,
    valid_approvals,
    deletion_count,
    eligible
FROM infrastructure_run_eligibility;


-- ============================================================
-- 32. DRIFT DETECTION
-- ============================================================

SELECT
    repository_id,
    environment,
    logical_name,
    drift_status,
    desired_properties,
    actual_properties
FROM infrastructure_drift
ORDER BY logical_name;


-- ============================================================
-- 33. EXECUTION TRANSACTION
--
-- The following transaction applies the planned changes.
-- It rolls back automatically if the procedure raises an error.
-- ============================================================

BEGIN;

CALL apply_infrastructure_run(
    (
        SELECT run_id
        FROM infrastructure_runs
        ORDER BY run_id DESC
        LIMIT 1
    ),
    (
        SELECT user_id
        FROM users
        WHERE username = 'platform_admin'
    )
);

COMMIT;


-- ============================================================
-- 34. INFRASTRUCTURE RETRIEVAL
-- ============================================================

SELECT
    r.repository_name,
    ir.environment,
    ir.logical_name,
    ir.resource_type,
    ir.actual_properties,
    ir.is_active,
    ir.updated_at
FROM infrastructure_resources ir
JOIN repositories r
  ON r.repository_id = ir.repository_id
ORDER BY r.repository_name, ir.logical_name;


-- ============================================================
-- 35. ENVIRONMENT AGGREGATION
-- ============================================================

SELECT *
FROM infrastructure_environment_summary
ORDER BY repository_id, environment;


-- ============================================================
-- 36. EXECUTION PERFORMANCE REPORT
-- ============================================================

SELECT *
FROM infrastructure_execution_summary
ORDER BY environment, status;


-- ============================================================
-- 37. AUDIT REPORT
-- ============================================================

SELECT
    a.audit_id,
    a.event_type,
    u.username,
    a.event_details,
    a.occurred_at
FROM infrastructure_audit a
LEFT JOIN users u
  ON u.user_id = a.actor_id
ORDER BY a.occurred_at DESC;


-- ============================================================
-- 38. RESOURCE DEPENDENCY REPORT
-- ============================================================

SELECT
    parent.logical_name AS dependent_resource,
    dependency.logical_name AS required_resource
FROM resource_dependencies rd

JOIN configuration_resources parent
  ON parent.configuration_resource_id =
     rd.configuration_resource_id

JOIN configuration_resources dependency
  ON dependency.configuration_resource_id =
     rd.depends_on_resource_id

ORDER BY parent.logical_name;


-- ============================================================
-- 39. FAILURE CASE VALIDATION
--
-- This query identifies unsafe specifications without
-- attempting to execute them.
-- ============================================================

SELECT
    configuration_resource_id,
    logical_name,
    resource_type,
    desired_properties
FROM configuration_resources
WHERE
    (
        resource_type = 'database'
        AND desired_properties ->> 'public_access' = 'true'
    )
    OR
    (
        resource_type = 'storage'
        AND (
            desired_properties ->> 'encryption' <> 'true'
            OR desired_properties ->> 'public_access' = 'true'
        )
    );


-- ============================================================
-- 40. OPERATION COUNTS
-- ============================================================

SELECT
    run_id,
    operation,
    COUNT(*) AS operation_count
FROM infrastructure_changes
GROUP BY run_id, operation
ORDER BY run_id, operation;
