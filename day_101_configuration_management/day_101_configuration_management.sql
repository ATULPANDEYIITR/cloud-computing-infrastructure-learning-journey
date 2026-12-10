/*
 * INFRASTRUCTURE CONFIGURATION MANAGEMENT DATABASE
 *
 * PostgreSQL 15+
 *
 * Models:
 * - Infrastructure environments
 * - Servers
 * - Configuration resources
 * - Desired and actual state
 * - Resource dependencies
 * - Configuration deployments
 * - Deployment approvals
 * - Idempotency
 * - Configuration drift
 * - Change history
 * - Server-level governance policies
 * - Deployment validation
 *
 * All deployment mutations are performed transactionally.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS config_mgmt;

SET search_path TO config_mgmt, public;

CREATE EXTENSION IF NOT EXISTS pgcrypto;


/* ============================================================
   1. DOMAIN TYPES
   ============================================================ */

CREATE TYPE resource_type AS ENUM (
    'package',
    'service',
    'file',
    'setting'
);

CREATE TYPE deployment_status AS ENUM (
    'created',
    'pending_approval',
    'approved',
    'applying',
    'succeeded',
    'failed',
    'rejected',
    'rolled_back'
);

CREATE TYPE approval_status AS ENUM (
    'pending',
    'approved',
    'rejected',
    'revoked'
);

CREATE TYPE change_action AS ENUM (
    'created',
    'updated',
    'deleted',
    'reconciled',
    'rolled_back'
);

CREATE TYPE drift_status AS ENUM (
    'detected',
    'reconciled',
    'accepted',
    'ignored'
);


/* ============================================================
   2. ENVIRONMENTS AND SERVERS
   ============================================================ */

CREATE TABLE environments (
    environment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    environment_name VARCHAR(100) NOT NULL UNIQUE,
    description TEXT,
    is_production BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_environment_name
        CHECK (environment_name ~ '^[a-zA-Z0-9_-]+$')
);


CREATE TABLE servers (
    server_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    environment_id BIGINT NOT NULL
        REFERENCES environments(environment_id)
        ON DELETE RESTRICT,

    hostname VARCHAR(253) NOT NULL UNIQUE,
    operating_system VARCHAR(100) NOT NULL,
    operating_system_version VARCHAR(100) NOT NULL,
    ip_address INET,

    status VARCHAR(20) NOT NULL DEFAULT 'active',
    last_seen_at TIMESTAMPTZ,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_server_status
        CHECK (status IN ('active', 'maintenance', 'retired'))
);


/* ============================================================
   3. USERS AND GOVERNANCE ROLES
   ============================================================ */

CREATE TABLE operators (
    operator_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    username VARCHAR(100) NOT NULL UNIQUE,
    email VARCHAR(255) NOT NULL UNIQUE,

    role VARCHAR(30) NOT NULL,

    active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_operator_role
        CHECK (
            role IN (
                'administrator',
                'configuration_engineer',
                'approver',
                'auditor',
                'read_only'
            )
        )
);


/* ============================================================
   4. SERVER CONFIGURATION RESOURCES
   ============================================================ */

CREATE TABLE configuration_resources (
    resource_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    server_id BIGINT NOT NULL
        REFERENCES servers(server_id)
        ON DELETE CASCADE,

    resource_key VARCHAR(150) NOT NULL,

    resource_type resource_type NOT NULL,

    resource_name VARCHAR(255) NOT NULL,

    desired_configuration JSONB NOT NULL,

    actual_configuration JSONB,

    desired_hash VARCHAR(64) GENERATED ALWAYS AS (
        encode(
            digest(
                convert_to(desired_configuration::text, 'UTF8'),
                'sha256'
            ),
            'hex'
        )
    ) STORED,

    actual_hash VARCHAR(64) GENERATED ALWAYS AS (
        CASE
            WHEN actual_configuration IS NULL THEN NULL
            ELSE encode(
                digest(
                    convert_to(actual_configuration::text, 'UTF8'),
                    'sha256'
                ),
                'hex'
            )
        END
    ) STORED,

    version BIGINT NOT NULL DEFAULT 1,

    managed BOOLEAN NOT NULL DEFAULT TRUE,

    last_applied_at TIMESTAMPTZ,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(server_id, resource_key),

    CONSTRAINT valid_resource_configuration
        CHECK (
            jsonb_typeof(desired_configuration) = 'object'
        ),

    CONSTRAINT valid_actual_configuration
        CHECK (
            actual_configuration IS NULL
            OR jsonb_typeof(actual_configuration) = 'object'
        ),

    CONSTRAINT positive_resource_version
        CHECK (version > 0)
);


/*
 * Resource-specific configuration validation.
 */

CREATE OR REPLACE FUNCTION validate_resource_configuration()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    configured_state TEXT;
    configured_mode TEXT;
BEGIN
    CASE NEW.resource_type

        WHEN 'package' THEN

            IF NOT (
                NEW.desired_configuration ? 'version'
            ) THEN
                RAISE EXCEPTION
                    'Package resource requires a version';
            END IF;

            IF jsonb_typeof(
                NEW.desired_configuration -> 'version'
            ) <> 'string' THEN
                RAISE EXCEPTION
                    'Package version must be a string';
            END IF;

            IF NEW.desired_configuration ->> 'version'
                !~ '^[0-9]+\.[0-9]+\.[0-9]+$' THEN
                RAISE EXCEPTION
                    'Package version must be pinned';
            END IF;

        WHEN 'service' THEN

            configured_state :=
                NEW.desired_configuration ->> 'state';

            IF configured_state NOT IN ('running', 'stopped') THEN
                RAISE EXCEPTION
                    'Invalid service state: %',
                    configured_state;
            END IF;

            IF jsonb_typeof(
                NEW.desired_configuration -> 'enabled'
            ) <> 'boolean' THEN
                RAISE EXCEPTION
                    'Service enabled must be boolean';
            END IF;

        WHEN 'file' THEN

            IF jsonb_typeof(
                NEW.desired_configuration -> 'content'
            ) <> 'string' THEN
                RAISE EXCEPTION
                    'File content must be a string';
            END IF;

            configured_mode := COALESCE(
                NEW.desired_configuration ->> 'mode',
                '0644'
            );

            IF configured_mode !~ '^0[0-7]{3}$' THEN
                RAISE EXCEPTION
                    'Invalid file permissions';
            END IF;

            IF NEW.resource_name ~ '(^/|(^|/)\.\.(/|$))' THEN
                RAISE EXCEPTION
                    'Unsafe file path';
            END IF;

        WHEN 'setting' THEN

            IF NOT (
                NEW.desired_configuration ? 'value'
            ) THEN
                RAISE EXCEPTION
                    'Setting value is required';
            END IF;

    END CASE;

    RETURN NEW;
END;
$$;


CREATE TRIGGER configuration_resource_validation
BEFORE INSERT OR UPDATE OF
    resource_type,
    resource_name,
    desired_configuration
ON configuration_resources
FOR EACH ROW
EXECUTE FUNCTION validate_resource_configuration();


/* ============================================================
   5. RESOURCE DEPENDENCIES
   ============================================================ */

CREATE TABLE resource_dependencies (
    resource_id BIGINT NOT NULL
        REFERENCES configuration_resources(resource_id)
        ON DELETE CASCADE,

    depends_on_resource_id BIGINT NOT NULL
        REFERENCES configuration_resources(resource_id)
        ON DELETE RESTRICT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    PRIMARY KEY(resource_id, depends_on_resource_id),

    CONSTRAINT no_self_dependency
        CHECK (resource_id <> depends_on_resource_id)
);


CREATE INDEX idx_resource_dependencies_parent
ON resource_dependencies(depends_on_resource_id);


/* ============================================================
   6. DEPLOYMENT REQUESTS
   ============================================================ */

CREATE TABLE deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    operation_key UUID NOT NULL UNIQUE,

    request_hash VARCHAR(64) NOT NULL,

    requested_by BIGINT NOT NULL
        REFERENCES operators(operator_id),

    status deployment_status NOT NULL DEFAULT 'created',

    description TEXT NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    approved_at TIMESTAMPTZ,

    started_at TIMESTAMPTZ,

    completed_at TIMESTAMPTZ,

    error_message TEXT,

    CONSTRAINT valid_request_hash
        CHECK (request_hash ~ '^[a-f0-9]{64}$'),

    CONSTRAINT valid_deployment_timestamps
        CHECK (
            completed_at IS NULL
            OR started_at IS NOT NULL
        )
);


CREATE TABLE deployment_resources (
    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id)
        ON DELETE CASCADE,

    resource_id BIGINT NOT NULL
        REFERENCES configuration_resources(resource_id)
        ON DELETE RESTRICT,

    previous_configuration JSONB,

    requested_configuration JSONB NOT NULL,

    applied_configuration JSONB,

    execution_status VARCHAR(20) NOT NULL DEFAULT 'pending',

    error_message TEXT,

    PRIMARY KEY(deployment_id, resource_id),

    CONSTRAINT valid_execution_status
        CHECK (
            execution_status IN (
                'pending',
                'applied',
                'unchanged',
                'failed',
                'rolled_back'
            )
        )
);


CREATE INDEX idx_deployments_status_created
ON deployments(status, created_at DESC);

CREATE INDEX idx_deployment_resources_resource
ON deployment_resources(resource_id);


/* ============================================================
   7. APPROVAL WORKFLOW
   ============================================================ */

CREATE TABLE deployment_approvals (
    approval_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id)
        ON DELETE CASCADE,

    approver_id BIGINT NOT NULL
        REFERENCES operators(operator_id),

    status approval_status NOT NULL DEFAULT 'pending',

    comments TEXT,

    decided_at TIMESTAMPTZ,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(deployment_id, approver_id)
);


CREATE INDEX idx_deployment_approvals_status
ON deployment_approvals(deployment_id, status);


/* ============================================================
   8. SERVER CONFIGURATION POLICIES
   ============================================================ */

CREATE TABLE server_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    environment_id BIGINT NOT NULL UNIQUE
        REFERENCES environments(environment_id)
        ON DELETE CASCADE,

    require_approval BOOLEAN NOT NULL DEFAULT TRUE,

    required_approvals INTEGER NOT NULL DEFAULT 1,

    prohibit_service_shutdown BOOLEAN NOT NULL DEFAULT FALSE,

    require_pinned_package_versions BOOLEAN NOT NULL DEFAULT TRUE,

    prohibit_direct_changes BOOLEAN NOT NULL DEFAULT TRUE,

    maximum_resources_per_deployment INTEGER NOT NULL DEFAULT 1000,

    allow_rollback BOOLEAN NOT NULL DEFAULT TRUE,

    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_required_approvals
        CHECK (required_approvals >= 0),

    CONSTRAINT valid_resource_limit
        CHECK (maximum_resources_per_deployment > 0)
);


/* ============================================================
   9. CONFIGURATION AUDIT HISTORY
   ============================================================ */

CREATE TABLE configuration_audit (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    resource_id BIGINT NOT NULL
        REFERENCES configuration_resources(resource_id)
        ON DELETE RESTRICT,

    deployment_id BIGINT
        REFERENCES deployments(deployment_id)
        ON DELETE SET NULL,

    operator_id BIGINT
        REFERENCES operators(operator_id),

    action change_action NOT NULL,

    previous_configuration JSONB,

    new_configuration JSONB,

    occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    description TEXT NOT NULL
);


CREATE INDEX idx_configuration_audit_resource_time
ON configuration_audit(resource_id, occurred_at DESC);

CREATE INDEX idx_configuration_audit_deployment
ON configuration_audit(deployment_id);


/* ============================================================
   10. CONFIGURATION DRIFT
   ============================================================ */

CREATE TABLE configuration_drift (
    drift_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    resource_id BIGINT NOT NULL
        REFERENCES configuration_resources(resource_id)
        ON DELETE CASCADE,

    expected_hash VARCHAR(64) NOT NULL,

    observed_hash VARCHAR(64),

    expected_configuration JSONB NOT NULL,

    observed_configuration JSONB,

    status drift_status NOT NULL DEFAULT 'detected',

    detected_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    resolved_at TIMESTAMPTZ,

    CONSTRAINT valid_drift_resolution
        CHECK (
            (status = 'detected' AND resolved_at IS NULL)
            OR
            (status <> 'detected' AND resolved_at IS NOT NULL)
        )
);


CREATE INDEX idx_configuration_drift_open
ON configuration_drift(resource_id, detected_at DESC)
WHERE status = 'detected';


/* ============================================================
   11. AUTOMATIC AUDIT TRIGGER
   ============================================================ */

CREATE OR REPLACE FUNCTION audit_configuration_change()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN

        INSERT INTO configuration_audit (
            resource_id,
            action,
            previous_configuration,
            new_configuration,
            description
        )
        VALUES (
            NEW.resource_id,
            'created',
            NULL,
            NEW.desired_configuration,
            'Configuration resource created.'
        );

        RETURN NEW;

    ELSIF TG_OP = 'UPDATE' THEN

        IF OLD.desired_configuration IS DISTINCT FROM
           NEW.desired_configuration THEN

            INSERT INTO configuration_audit (
                resource_id,
                action,
                previous_configuration,
                new_configuration,
                description
            )
            VALUES (
                NEW.resource_id,
                'updated',
                OLD.desired_configuration,
                NEW.desired_configuration,
                'Desired configuration modified.'
            );

        END IF;

        RETURN NEW;
    END IF;

    RETURN NULL;
END;
$$;


CREATE TRIGGER configuration_audit_trigger
AFTER INSERT OR UPDATE
ON configuration_resources
FOR EACH ROW
EXECUTE FUNCTION audit_configuration_change();


/* ============================================================
   12. APPROVAL ELIGIBILITY
   ============================================================ */

CREATE OR REPLACE FUNCTION deployment_is_approved(
    p_deployment_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    requester_id BIGINT;
    required_count INTEGER;
    approved_count INTEGER;
    production_environment BOOLEAN;
    approval_required BOOLEAN;
BEGIN
    SELECT d.requested_by
    INTO requester_id
    FROM deployments d
    WHERE d.deployment_id = p_deployment_id;

    IF requester_id IS NULL THEN
        RETURN FALSE;
    END IF;

    SELECT
        sp.required_approvals,
        sp.require_approval,
        e.is_production
    INTO
        required_count,
        approval_required,
        production_environment
    FROM deployments d
    JOIN deployment_resources dr
        ON dr.deployment_id = d.deployment_id
    JOIN configuration_resources cr
        ON cr.resource_id = dr.resource_id
    JOIN servers s
        ON s.server_id = cr.server_id
    JOIN environments e
        ON e.environment_id = s.environment_id
    JOIN server_policies sp
        ON sp.environment_id = e.environment_id
    WHERE d.deployment_id = p_deployment_id
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN FALSE;
    END IF;

    IF NOT approval_required AND NOT production_environment THEN
        RETURN TRUE;
    END IF;

    SELECT COUNT(*)
    INTO approved_count
    FROM deployment_approvals da
    JOIN operators o
        ON o.operator_id = da.approver_id
    WHERE da.deployment_id = p_deployment_id
      AND da.status = 'approved'
      AND o.active = TRUE
      AND o.role IN ('approver', 'administrator')
      AND da.approver_id <> requester_id;

    RETURN approved_count >= required_count;
END;
$$;


/* ============================================================
   13. DEPLOYMENT ELIGIBILITY
   ============================================================ */

CREATE OR REPLACE FUNCTION deployment_is_eligible(
    p_deployment_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    deployment_state deployment_status;
    resource_count INTEGER;
    resource_limit INTEGER;
    production_environment BOOLEAN;
    approval_required BOOLEAN;
BEGIN
    SELECT status
    INTO deployment_state
    FROM deployments
    WHERE deployment_id = p_deployment_id
    FOR UPDATE;

    IF NOT FOUND OR deployment_state NOT IN (
        'created',
        'pending_approval',
        'approved'
    ) THEN
        RETURN FALSE;
    END IF;

    SELECT
        COUNT(*),
        MAX(sp.maximum_resources_per_deployment),
        BOOL_OR(e.is_production),
        BOOL_OR(sp.require_approval)
    INTO
        resource_count,
        resource_limit,
        production_environment,
        approval_required
    FROM deployment_resources dr
    JOIN configuration_resources cr
        ON cr.resource_id = dr.resource_id
    JOIN servers s
        ON s.server_id = cr.server_id
    JOIN environments e
        ON e.environment_id = s.environment_id
    JOIN server_policies sp
        ON sp.environment_id = e.environment_id
    WHERE dr.deployment_id = p_deployment_id;

    IF resource_count = 0 OR resource_count > resource_limit THEN
        RETURN FALSE;
    END IF;

    /*
     * A deployment may not mix environments.
     */
    IF (
        SELECT COUNT(DISTINCT s.environment_id)
        FROM deployment_resources dr
        JOIN configuration_resources cr
            ON cr.resource_id = dr.resource_id
        JOIN servers s
            ON s.server_id = cr.server_id
        WHERE dr.deployment_id = p_deployment_id
    ) <> 1 THEN
        RETURN FALSE;
    END IF;

    /*
     * Every deployment item must still match its requested
     * desired configuration.
     */
    IF EXISTS (
        SELECT 1
        FROM deployment_resources dr
        JOIN configuration_resources cr
            ON cr.resource_id = dr.resource_id
        WHERE dr.deployment_id = p_deployment_id
          AND dr.requested_configuration IS DISTINCT FROM
              cr.desired_configuration
    ) THEN
        RETURN FALSE;
    END IF;

    /*
     * Enforce server-specific shutdown restrictions.
     */
    IF EXISTS (
        SELECT 1
        FROM deployment_resources dr
        JOIN configuration_resources cr
            ON cr.resource_id = dr.resource_id
        JOIN servers s
            ON s.server_id = cr.server_id
        JOIN server_policies sp
            ON sp.environment_id = s.environment_id
        WHERE dr.deployment_id = p_deployment_id
          AND sp.prohibit_service_shutdown = TRUE
          AND cr.resource_type = 'service'
          AND dr.requested_configuration ->> 'state' = 'stopped'
    ) THEN
        RETURN FALSE;
    END IF;

    IF approval_required OR production_environment THEN
        IF NOT deployment_is_approved(p_deployment_id) THEN
            RETURN FALSE;
        END IF;
    END IF;

    RETURN TRUE;
END;
$$;


/* ============================================================
   14. TRANSACTIONAL DEPLOYMENT PROCESSOR
   ============================================================ */

CREATE OR REPLACE PROCEDURE apply_deployment(
    p_deployment_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    item RECORD;
    current_revision BIGINT;
BEGIN
    /*
     * Serialize processing of the same deployment.
     */
    SELECT 1
    FROM deployments
    WHERE deployment_id = p_deployment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deployment does not exist';
    END IF;

    IF NOT deployment_is_eligible(p_deployment_id) THEN
        RAISE EXCEPTION
            'Deployment is not eligible for execution';
    END IF;

    UPDATE deployments
    SET
        status = 'applying',
        started_at = NOW(),
        error_message = NULL
    WHERE deployment_id = p_deployment_id;

    /*
     * Resource-level locks prevent concurrent updates to the
     * same resource rows.
     */
    FOR item IN
        SELECT
            dr.resource_id,
            dr.requested_configuration,
            dr.previous_configuration,
            cr.actual_configuration,
            cr.desired_configuration,
            cr.version,
            cr.resource_type,
            cr.resource_name,
            cr.server_id
        FROM deployment_resources dr
        JOIN configuration_resources cr
            ON cr.resource_id = dr.resource_id
        WHERE dr.deployment_id = p_deployment_id
        ORDER BY dr.resource_id
        FOR UPDATE OF cr
    LOOP

        IF item.actual_configuration IS NOT DISTINCT FROM
           item.requested_configuration THEN

            UPDATE deployment_resources
            SET
                previous_configuration = item.actual_configuration,
                applied_configuration = item.actual_configuration,
                execution_status = 'unchanged'
            WHERE deployment_id = p_deployment_id
              AND resource_id = item.resource_id;

        ELSE

            UPDATE deployment_resources
            SET
                previous_configuration = item.actual_configuration,
                applied_configuration = item.requested_configuration,
                execution_status = 'applied'
            WHERE deployment_id = p_deployment_id
              AND resource_id = item.resource_id;

            UPDATE configuration_resources
            SET
                actual_configuration =
                    item.requested_configuration,
                last_applied_at = NOW(),
                updated_at = NOW(),
                version = version + 1
            WHERE resource_id = item.resource_id;

            INSERT INTO configuration_audit (
                resource_id,
                deployment_id,
                action,
                previous_configuration,
                new_configuration,
                description
            )
            VALUES (
                item.resource_id,
                p_deployment_id,
                'reconciled',
                item.actual_configuration,
                item.requested_configuration,
                'Configuration applied by deployment processor.'
            );

        END IF;

    END LOOP;

    UPDATE deployments
    SET
        status = 'succeeded',
        completed_at = NOW()
    WHERE deployment_id = p_deployment_id;

EXCEPTION
    WHEN OTHERS THEN
        /*
         * An uncaught error rolls back the procedure's database
         * transaction when the calling transaction is aborted.
         * External server changes require compensating actions.
         */
        UPDATE deployments
        SET
            status = 'failed',
            completed_at = NOW(),
            error_message = SQLERRM
        WHERE deployment_id = p_deployment_id;

        RAISE;
END;
$$;


/* ============================================================
   15. DRIFT DETECTION
   ============================================================ */

CREATE OR REPLACE FUNCTION detect_configuration_drift()
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    detected_count INTEGER;
BEGIN
    INSERT INTO configuration_drift (
        resource_id,
        expected_hash,
        observed_hash,
        expected_configuration,
        observed_configuration,
        status
    )
    SELECT
        cr.resource_id,
        cr.desired_hash,
        cr.actual_hash,
        cr.desired_configuration,
        cr.actual_configuration,
        'detected'
    FROM configuration_resources cr
    WHERE cr.managed = TRUE
      AND cr.actual_configuration IS DISTINCT FROM
          cr.desired_configuration
      AND NOT EXISTS (
          SELECT 1
          FROM configuration_drift cd
          WHERE cd.resource_id = cr.resource_id
            AND cd.status = 'detected'
      );

    GET DIAGNOSTICS detected_count = ROW_COUNT;

    RETURN detected_count;
END;
$$;


/* ============================================================
   16. REPORTING VIEWS
   ============================================================ */

CREATE VIEW server_configuration_report AS
SELECT
    s.server_id,
    s.hostname,
    e.environment_name,
    e.is_production,

    COUNT(cr.resource_id) AS total_resources,

    COUNT(cr.resource_id) FILTER (
        WHERE cr.actual_configuration IS NOT NULL
    ) AS configured_resources,

    COUNT(cr.resource_id) FILTER (
        WHERE cr.actual_configuration IS DISTINCT FROM
              cr.desired_configuration
    ) AS drifted_resources,

    COUNT(cr.resource_id) FILTER (
        WHERE cr.actual_configuration IS NOT NULL
          AND cr.actual_configuration = cr.desired_configuration
    ) AS compliant_resources

FROM servers s
JOIN environments e
    ON e.environment_id = s.environment_id
LEFT JOIN configuration_resources cr
    ON cr.server_id = s.server_id

GROUP BY
    s.server_id,
    s.hostname,
    e.environment_name,
    e.is_production;


CREATE VIEW deployment_summary AS
SELECT
    d.deployment_id,
    d.operation_key,
    d.status,
    o.username AS requester,
    d.created_at,
    d.completed_at,

    COUNT(dr.resource_id) AS total_resources,

    COUNT(dr.resource_id) FILTER (
        WHERE dr.execution_status = 'applied'
    ) AS changed_resources,

    COUNT(dr.resource_id) FILTER (
        WHERE dr.execution_status = 'unchanged'
    ) AS unchanged_resources,

    COUNT(dr.resource_id) FILTER (
        WHERE dr.execution_status = 'failed'
    ) AS failed_resources

FROM deployments d
JOIN operators o
    ON o.operator_id = d.requested_by
LEFT JOIN deployment_resources dr
    ON dr.deployment_id = d.deployment_id

GROUP BY
    d.deployment_id,
    d.operation_key,
    d.status,
    o.username,
    d.created_at,
    d.completed_at;


/* ============================================================
   17. SAMPLE ENVIRONMENTS
   ============================================================ */

INSERT INTO environments (
    environment_name,
    description,
    is_production
)
VALUES
    (
        'development',
        'Development infrastructure',
        FALSE
    ),
    (
        'staging',
        'Pre-production infrastructure',
        FALSE
    ),
    (
        'production',
        'Production infrastructure',
        TRUE
    );


/* ============================================================
   18. SAMPLE OPERATORS
   ============================================================ */

INSERT INTO operators (
    username,
    email,
    role
)
VALUES
    (
        'config_admin',
        'config-admin@example.org',
        'administrator'
    ),
    (
        'engineer_01',
        'engineer@example.org',
        'configuration_engineer'
    ),
    (
        'approver_01',
        'approver@example.org',
        'approver'
    ),
    (
        'auditor_01',
        'auditor@example.org',
        'auditor'
    );


/* ============================================================
   19. SAMPLE SERVER INVENTORY
   ============================================================ */

INSERT INTO servers (
    environment_id,
    hostname,
    operating_system,
    operating_system_version,
    ip_address
)
SELECT
    environment_id,
    'web-dev-01',
    'Ubuntu',
    '24.04',
    '10.10.1.10'::inet
FROM environments
WHERE environment_name = 'development';


INSERT INTO servers (
    environment_id,
    hostname,
    operating_system,
    operating_system_version,
    ip_address
)
SELECT
    environment_id,
    'web-prod-01',
    'Ubuntu',
    '24.04',
    '10.20.1.10'::inet
FROM environments
WHERE environment_name = 'production';


/* ============================================================
   20. SAMPLE ENVIRONMENT POLICIES
   ============================================================ */

INSERT INTO server_policies (
    environment_id,
    require_approval,
    required_approvals,
    prohibit_service_shutdown,
    require_pinned_package_versions,
    prohibit_direct_changes,
    maximum_resources_per_deployment
)
SELECT
    environment_id,
    FALSE,
    0,
    FALSE,
    TRUE,
    FALSE,
    100
FROM environments
WHERE environment_name = 'development';


INSERT INTO server_policies (
    environment_id,
    require_approval,
    required_approvals,
    prohibit_service_shutdown,
    require_pinned_package_versions,
    prohibit_direct_changes,
    maximum_resources_per_deployment
)
SELECT
    environment_id,
    TRUE,
    1,
    TRUE,
    TRUE,
    TRUE,
    500
FROM environments
WHERE environment_name = 'production';


/* ============================================================
   21. SAMPLE DESIRED CONFIGURATIONS
   ============================================================ */

INSERT INTO configuration_resources (
    server_id,
    resource_key,
    resource_type,
    resource_name,
    desired_configuration,
    actual_configuration
)
SELECT
    server_id,
    'nginx-package',
    'package',
    'nginx',
    '{"version":"1.26.2"}'::jsonb,
    '{"version":"1.26.2"}'::jsonb
FROM servers
WHERE hostname = 'web-dev-01';


INSERT INTO configuration_resources (
    server_id,
    resource_key,
    resource_type,
    resource_name,
    desired_configuration,
    actual_configuration
)
SELECT
    server_id,
    'nginx-config',
    'file',
    'etc/nginx/nginx.conf',
    '{"content":"worker_processes auto;","mode":"0644"}'::jsonb,
    '{"content":"worker_processes auto;","mode":"0644"}'::jsonb
FROM servers
WHERE hostname = 'web-dev-01';


INSERT INTO configuration_resources (
    server_id,
    resource_key,
    resource_type,
    resource_name,
    desired_configuration,
    actual_configuration
)
SELECT
    server_id,
    'nginx-service',
    'service',
    'nginx',
    '{"state":"running","enabled":true}'::jsonb,
    '{"state":"stopped","enabled":false}'::jsonb
FROM servers
WHERE hostname = 'web-dev-01';


INSERT INTO configuration_resources (
    server_id,
    resource_key,
    resource_type,
    resource_name,
    desired_configuration,
    actual_configuration
)
SELECT
    server_id,
    'application-port',
    'setting',
    'application.port',
    '{"value":8080}'::jsonb,
    '{"value":8080}'::jsonb
FROM servers
WHERE hostname = 'web-dev-01';


/* ============================================================
   22. SAMPLE RESOURCE DEPENDENCIES
   ============================================================ */

INSERT INTO resource_dependencies (
    resource_id,
    depends_on_resource_id
)
SELECT
    child.resource_id,
    parent.resource_id
FROM configuration_resources child
JOIN configuration_resources parent
    ON parent.server_id = child.server_id
WHERE
    (
        child.resource_key = 'nginx-config'
        AND parent.resource_key = 'nginx-package'
    )
    OR
    (
        child.resource_key = 'nginx-service'
        AND parent.resource_key = 'nginx-package'
    )
    OR
    (
        child.resource_key = 'nginx-service'
        AND parent.resource_key = 'nginx-config'
    );


/* ============================================================
   23. SAMPLE DEPLOYMENT REQUEST
   ============================================================ */

INSERT INTO deployments (
    operation_key,
    request_hash,
    requested_by,
    status,
    description
)
SELECT
    '11111111-1111-4111-8111-111111111111'::uuid,
    encode(
        digest(
            convert_to('development-nginx-deployment-001', 'UTF8'),
            'sha256'
        ),
        'hex'
    ),
    operator_id,
    'created',
    'Reconcile nginx development infrastructure.'
FROM operators
WHERE username = 'engineer_01';


INSERT INTO deployment_resources (
    deployment_id,
    resource_id,
    requested_configuration
)
SELECT
    d.deployment_id,
    cr.resource_id,
    cr.desired_configuration
FROM deployments d
JOIN configuration_resources cr
    ON TRUE
JOIN servers s
    ON s.server_id = cr.server_id
JOIN environments e
    ON e.environment_id = s.environment_id
WHERE d.operation_key =
    '11111111-1111-4111-8111-111111111111'::uuid
  AND e.environment_name = 'development';


/* ============================================================
   24. IDEMPOTENCY AND DUPLICATE REQUEST CHECK
   ============================================================ */

SELECT
    operation_key,
    request_hash,
    status
FROM deployments
WHERE operation_key =
    '11111111-1111-4111-8111-111111111111'::uuid;


/*
 * The UNIQUE constraint on operation_key prevents duplicate
 * deployment records. A production API must also compare
 * request_hash before returning a previous result.
 */


/* ============================================================
   25. APPROVAL EXAMPLE
   ============================================================ */

INSERT INTO deployment_approvals (
    deployment_id,
    approver_id,
    status,
    comments,
    decided_at
)
SELECT
    d.deployment_id,
    o.operator_id,
    'approved',
    'Configuration change reviewed.',
    NOW()
FROM deployments d
CROSS JOIN operators o
WHERE d.operation_key =
    '11111111-1111-4111-8111-111111111111'::uuid
  AND o.username = 'approver_01';


/* ============================================================
   26. RETRIEVAL QUERIES
   ============================================================ */

-- Complete server inventory.

SELECT
    hostname,
    operating_system,
    operating_system_version,
    status
FROM servers
ORDER BY hostname;


-- Desired and actual configuration comparison.

SELECT
    s.hostname,
    cr.resource_key,
    cr.resource_type,
    cr.desired_configuration,
    cr.actual_configuration,
    cr.desired_hash,
    cr.actual_hash,
    cr.version
FROM configuration_resources cr
JOIN servers s
    ON s.server_id = cr.server_id
ORDER BY s.hostname, cr.resource_key;


/* ============================================================
   27. VALIDATION QUERIES
   ============================================================ */

-- Resources with configuration drift.

SELECT
    resource_id,
    resource_key,
    desired_configuration,
    actual_configuration
FROM configuration_resources
WHERE actual_configuration IS DISTINCT FROM
      desired_configuration;


-- Missing actual configuration.

SELECT
    resource_id,
    resource_key,
    resource_name
FROM configuration_resources
WHERE actual_configuration IS NULL;


-- Invalid service states are prevented by the resource trigger
-- for desired state. This query audits existing actual state.

SELECT
    resource_id,
    resource_name,
    actual_configuration
FROM configuration_resources
WHERE resource_type = 'service'
  AND actual_configuration IS NOT NULL
  AND actual_configuration ->> 'state'
      NOT IN ('running', 'stopped');


/* ============================================================
   28. AGGREGATION AND COMPLIANCE REPORTING
   ============================================================ */

SELECT *
FROM server_configuration_report
ORDER BY environment_name, hostname;


SELECT
    environment_name,
    SUM(total_resources) AS total_resources,
    SUM(compliant_resources) AS compliant_resources,
    SUM(drifted_resources) AS drifted_resources,
    ROUND(
        100.0 * SUM(compliant_resources) /
        NULLIF(SUM(total_resources), 0),
        2
    ) AS compliance_percentage
FROM server_configuration_report
GROUP BY environment_name
ORDER BY environment_name;


/* ============================================================
   29. CTE: DEPENDENCY ANALYSIS
   ============================================================ */

WITH RECURSIVE dependency_tree AS (
    SELECT
        rd.resource_id,
        rd.depends_on_resource_id,
        1 AS depth,
        ARRAY[
            rd.resource_id,
            rd.depends_on_resource_id
        ]::BIGINT[] AS dependency_path
    FROM resource_dependencies rd

    UNION ALL

    SELECT
        dt.resource_id,
        rd.depends_on_resource_id,
        dt.depth + 1,
        dt.dependency_path || rd.depends_on_resource_id
    FROM dependency_tree dt
    JOIN resource_dependencies rd
        ON rd.resource_id = dt.depends_on_resource_id
    WHERE NOT (
        rd.depends_on_resource_id = ANY(dt.dependency_path)
    )
)
SELECT
    dt.resource_id,
    child.resource_key AS resource,
    parent.resource_key AS dependency,
    dt.depth
FROM dependency_tree dt
JOIN configuration_resources child
    ON child.resource_id = dt.resource_id
JOIN configuration_resources parent
    ON parent.resource_id = dt.depends_on_resource_id
ORDER BY dt.resource_id, dt.depth;


/* ============================================================
   30. DRIFT DETECTION EXECUTION
   ============================================================ */

SELECT detect_configuration_drift() AS newly_detected_drift;


SELECT
    cd.drift_id,
    cr.resource_key,
    cd.expected_hash,
    cd.observed_hash,
    cd.status,
    cd.detected_at
FROM configuration_drift cd
JOIN configuration_resources cr
    ON cr.resource_id = cd.resource_id
WHERE cd.status = 'detected'
ORDER BY cd.detected_at DESC;


/* ============================================================
   31. DEPLOYMENT ELIGIBILITY REPORT
   ============================================================ */

SELECT
    d.deployment_id,
    d.operation_key,
    d.status,
    deployment_is_approved(d.deployment_id) AS approval_satisfied,
    deployment_is_eligible(d.deployment_id) AS merge_like_execution_eligibility
FROM deployments d
ORDER BY d.deployment_id;


/* ============================================================
   32. PROCESS DEVELOPMENT DEPLOYMENT
   ============================================================ */

DO $$
DECLARE
    target_deployment BIGINT;
BEGIN
    SELECT deployment_id
    INTO target_deployment
    FROM deployments
    WHERE operation_key =
        '11111111-1111-4111-8111-111111111111'::uuid;

    IF target_deployment IS NULL THEN
        RAISE EXCEPTION 'Sample deployment not found';
    END IF;

    IF NOT deployment_is_eligible(target_deployment) THEN
        RAISE NOTICE 'Deployment is not eligible.';
    ELSE
        CALL apply_deployment(target_deployment);
    END IF;
END;
$$;


/* ============================================================
   33. POST-DEPLOYMENT VALIDATION
   ============================================================ */

SELECT
    deployment_id,
    status,
    started_at,
    completed_at,
    error_message
FROM deployments
ORDER BY deployment_id DESC;


SELECT
    hostname,
    resource_key,
    desired_configuration,
    actual_configuration,
    version,
    last_applied_at
FROM configuration_resources cr
JOIN servers s
    ON s.server_id = cr.server_id
ORDER BY hostname, resource_key;


/* ============================================================
   34. DRIFT RECONCILIATION REPORT
   ============================================================ */

SELECT
    cr.resource_key,
    cr.desired_configuration,
    cr.actual_configuration,
    CASE
        WHEN cr.actual_configuration IS NULL
            THEN 'NOT_CONFIGURED'
        WHEN cr.actual_configuration =
             cr.desired_configuration
            THEN 'COMPLIANT'
        ELSE 'DRIFTED'
    END AS compliance_state
FROM configuration_resources cr;


/* ============================================================
   35. OPERATIONAL AUDIT REPORT
   ============================================================ */

SELECT
    ca.audit_id,
    cr.resource_key,
    ca.action,
    ca.previous_configuration,
    ca.new_configuration,
    ca.description,
    ca.occurred_at
FROM configuration_audit ca
JOIN configuration_resources cr
    ON cr.resource_id = ca.resource_id
ORDER BY ca.occurred_at DESC;


/* ============================================================
   36. IDEMPOTENCY SAFETY TEST
   ============================================================ */

DO $$
DECLARE
    duplicate_count INTEGER;
BEGIN
    SELECT COUNT(*)
    INTO duplicate_count
    FROM deployments
    WHERE operation_key =
        '11111111-1111-4111-8111-111111111111'::uuid;

    IF duplicate_count <> 1 THEN
        RAISE EXCEPTION
            'Idempotency uniqueness constraint failed';
    END IF;
END;
$$;


/* ============================================================
   37. DATABASE INDEXES FOR OPERATIONAL QUERIES
   ============================================================ */

CREATE INDEX IF NOT EXISTS idx_configuration_resources_server_type
ON configuration_resources(server_id, resource_type);

CREATE INDEX IF NOT EXISTS idx_configuration_resources_desired_json
ON configuration_resources
USING GIN(desired_configuration);

CREATE INDEX IF NOT EXISTS idx_configuration_resources_actual_json
ON configuration_resources
USING GIN(actual_configuration);

CREATE INDEX IF NOT EXISTS idx_deployment_resources_execution
ON deployment_resources(deployment_id, execution_status);


/*
 * JSONB GIN indexes support containment and key-existence queries.
 * B-tree indexes support server/resource joins and ordered retrieval.
 */


/* ============================================================
   38. OPERATIONAL TRANSACTION BOUNDARY
   ============================================================ */

COMMIT;


/*
 * PRODUCTION IMPLEMENTATION NOTES
 *
 * 1. Database transactions cannot atomically control external servers.
 *    Infrastructure adapters require compensating actions.
 *
 * 2. Deployment workers should use distributed locks or leases.
 *
 * 3. Application authorization must verify operator permissions.
 *
 * 4. Deployment operation keys must be associated with immutable
 *    canonical request hashes.
 *
 * 5. Credentials and secrets must not be stored in ordinary
 *    configuration JSONB documents.
 *
 * 6. External execution should use authenticated, least-privilege
 *    service identities.
 *
 * 7. Database access must be restricted with role grants and
 *    environment-level authorization.
 *
 * 8. Production deployments should use append-only audit controls
 *    and independent backup retention.
 */
