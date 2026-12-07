-- ============================================================
-- TERRAFORM STATE MANAGEMENT DATABASE
-- PostgreSQL 15+
--
-- Domain:
--   State files
--   Remote state backends
--   Workspaces
--   State versions and lineage
--   State locking
--   Collaboration
--   Access control
--   Snapshots and recovery
--   Integrity verification
--   Audit history
--
-- This database models state-management metadata.
-- It does not replace Terraform's native state serialization
-- or the locking protocol of a real Terraform backend.
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS terraform_governance;

SET search_path TO terraform_governance, public;

-- ------------------------------------------------------------
-- ENUM TYPES
-- ------------------------------------------------------------

CREATE TYPE backend_type AS ENUM (
    'LOCAL',
    'S3',
    'AZURE_BLOB',
    'GCS',
    'CONSUL',
    'CUSTOM'
);

CREATE TYPE workspace_status AS ENUM (
    'ACTIVE',
    'LOCKED',
    'ARCHIVED'
);

CREATE TYPE resource_status AS ENUM (
    'ACTIVE',
    'TAINTED',
    'DEPOSED'
);

CREATE TYPE lock_status AS ENUM (
    'ACQUIRED',
    'RELEASED',
    'EXPIRED',
    'FORCE_RELEASED'
);

CREATE TYPE operation_type AS ENUM (
    'PLAN',
    'APPLY',
    'DESTROY',
    'PULL',
    'PUSH',
    'RESTORE',
    'MIGRATE'
);

CREATE TYPE actor_role AS ENUM (
    'ADMINISTRATOR',
    'STATE_OPERATOR',
    'AUDITOR',
    'READ_ONLY'
);

CREATE TYPE snapshot_status AS ENUM (
    'VALID',
    'CORRUPTED',
    'RESTORED',
    'RETAINED'
);

-- ------------------------------------------------------------
-- BACKENDS
-- ------------------------------------------------------------

CREATE TABLE state_backends (
    backend_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    backend_name VARCHAR(120) NOT NULL UNIQUE,

    backend_type backend_type NOT NULL,

    endpoint TEXT,

    storage_location TEXT NOT NULL,

    encryption_enabled BOOLEAN NOT NULL DEFAULT TRUE,

    versioning_enabled BOOLEAN NOT NULL DEFAULT TRUE,

    locking_supported BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CHECK (length(trim(backend_name)) > 0),

    CHECK (length(trim(storage_location)) > 0),

    CHECK (
        backend_type <> 'LOCAL'
        OR locking_supported = TRUE
    )
);

-- ------------------------------------------------------------
-- ORGANIZATIONS AND USERS
-- ------------------------------------------------------------

CREATE TABLE organizations (
    organization_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    organization_name VARCHAR(150) NOT NULL UNIQUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE actors (
    actor_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    organization_id BIGINT NOT NULL
        REFERENCES organizations(organization_id),

    username VARCHAR(100) NOT NULL,

    email VARCHAR(255) NOT NULL,

    role actor_role NOT NULL,

    active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (organization_id, username),

    UNIQUE (organization_id, email)
);

-- ------------------------------------------------------------
-- WORKSPACES
-- ------------------------------------------------------------

CREATE TABLE workspaces (
    workspace_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    organization_id BIGINT NOT NULL
        REFERENCES organizations(organization_id),

    backend_id BIGINT NOT NULL
        REFERENCES state_backends(backend_id),

    workspace_name VARCHAR(120) NOT NULL,

    environment VARCHAR(40) NOT NULL,

    status workspace_status NOT NULL DEFAULT 'ACTIVE',

    current_serial BIGINT NOT NULL DEFAULT 0,

    lineage UUID NOT NULL DEFAULT gen_random_uuid(),

    state_key TEXT NOT NULL,

    created_by BIGINT NOT NULL REFERENCES actors(actor_id),

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (organization_id, workspace_name),

    UNIQUE (backend_id, state_key),

    CHECK (current_serial >= 0),

    CHECK (length(trim(workspace_name)) > 0),

    CHECK (length(trim(state_key)) > 0),

    CHECK (environment IN (
        'development',
        'testing',
        'staging',
        'production'
    ))
);

CREATE INDEX idx_workspace_organization
    ON workspaces(organization_id);

CREATE INDEX idx_workspace_backend
    ON workspaces(backend_id, status);

-- ------------------------------------------------------------
-- WORKSPACE MEMBERSHIP
-- ------------------------------------------------------------

CREATE TABLE workspace_members (
    workspace_id BIGINT NOT NULL
        REFERENCES workspaces(workspace_id),

    actor_id BIGINT NOT NULL
        REFERENCES actors(actor_id),

    assigned_role actor_role NOT NULL,

    granted_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    PRIMARY KEY (workspace_id, actor_id)
);

CREATE INDEX idx_workspace_member_actor
    ON workspace_members(actor_id);

-- ------------------------------------------------------------
-- STATE VERSIONS
-- ------------------------------------------------------------

CREATE TABLE state_versions (
    state_version_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    workspace_id BIGINT NOT NULL
        REFERENCES workspaces(workspace_id),

    serial BIGINT NOT NULL,

    lineage UUID NOT NULL,

    format_version INTEGER NOT NULL DEFAULT 4,

    terraform_version VARCHAR(40) NOT NULL,

    state_checksum CHAR(64) NOT NULL,

    encrypted_object_key TEXT NOT NULL,

    resource_count INTEGER NOT NULL DEFAULT 0,

    operation operation_type NOT NULL,

    created_by BIGINT NOT NULL REFERENCES actors(actor_id),

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (workspace_id, serial),

    CHECK (serial >= 0),

    CHECK (format_version > 0),

    CHECK (resource_count >= 0),

    CHECK (state_checksum ~ '^[a-fA-F0-9]{64}$'),

    CHECK (length(trim(encrypted_object_key)) > 0)
);

CREATE INDEX idx_state_version_latest
    ON state_versions(workspace_id, serial DESC);

CREATE INDEX idx_state_version_lineage
    ON state_versions(workspace_id, lineage);

-- ------------------------------------------------------------
-- RESOURCES
-- ------------------------------------------------------------

CREATE TABLE managed_resources (
    resource_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    workspace_id BIGINT NOT NULL
        REFERENCES workspaces(workspace_id),

    resource_address TEXT NOT NULL,

    resource_type VARCHAR(150) NOT NULL,

    resource_name VARCHAR(150) NOT NULL,

    provider_name VARCHAR(150) NOT NULL,

    status resource_status NOT NULL DEFAULT 'ACTIVE',

    attributes JSONB NOT NULL DEFAULT '{}'::jsonb,

    sensitive_attribute_keys TEXT[] NOT NULL DEFAULT '{}',

    first_seen_serial BIGINT NOT NULL,

    last_seen_serial BIGINT NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (workspace_id, resource_address),

    CHECK (jsonb_typeof(attributes) = 'object'),

    CHECK (first_seen_serial >= 0),

    CHECK (last_seen_serial >= first_seen_serial),

    CHECK (length(trim(resource_address)) > 0)
);

CREATE INDEX idx_managed_resource_workspace
    ON managed_resources(workspace_id, status);

CREATE INDEX idx_managed_resource_attributes
    ON managed_resources USING GIN(attributes);

-- ------------------------------------------------------------
-- STATE LOCKS
-- ------------------------------------------------------------

CREATE TABLE state_locks (
    lock_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    workspace_id BIGINT NOT NULL
        REFERENCES workspaces(workspace_id),

    actor_id BIGINT NOT NULL
        REFERENCES actors(actor_id),

    lock_status lock_status NOT NULL DEFAULT 'ACQUIRED',

    operation operation_type NOT NULL,

    lock_message TEXT,

    acquired_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    expires_at TIMESTAMPTZ,

    released_at TIMESTAMPTZ,

    CHECK (
        expires_at IS NULL
        OR expires_at > acquired_at
    ),

    CHECK (
        released_at IS NULL
        OR released_at >= acquired_at
    )
);

-- At most one active lock per workspace.
CREATE UNIQUE INDEX idx_one_active_workspace_lock
    ON state_locks(workspace_id)
    WHERE lock_status = 'ACQUIRED';

CREATE INDEX idx_state_locks_history
    ON state_locks(workspace_id, acquired_at DESC);

-- ------------------------------------------------------------
-- SNAPSHOTS AND BACKUPS
-- ------------------------------------------------------------

CREATE TABLE state_snapshots (
    snapshot_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    workspace_id BIGINT NOT NULL
        REFERENCES workspaces(workspace_id),

    state_version_id BIGINT NOT NULL
        REFERENCES state_versions(state_version_id),

    snapshot_status snapshot_status NOT NULL DEFAULT 'VALID',

    checksum CHAR(64) NOT NULL,

    encrypted_backup_key TEXT NOT NULL,

    retention_until TIMESTAMPTZ,

    created_by BIGINT NOT NULL
        REFERENCES actors(actor_id),

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CHECK (checksum ~ '^[a-fA-F0-9]{64}$')
);

CREATE INDEX idx_snapshot_workspace
    ON state_snapshots(workspace_id, created_at DESC);

-- ------------------------------------------------------------
-- STATE OPERATIONS
-- ------------------------------------------------------------

CREATE TABLE state_operations (
    operation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    workspace_id BIGINT NOT NULL
        REFERENCES workspaces(workspace_id),

    actor_id BIGINT NOT NULL
        REFERENCES actors(actor_id),

    operation operation_type NOT NULL,

    started_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    completed_at TIMESTAMPTZ,

    success BOOLEAN,

    error_code VARCHAR(80),

    error_message TEXT,

    source_serial BIGINT,

    resulting_serial BIGINT,

    CHECK (
        completed_at IS NULL
        OR completed_at >= started_at
    )
);

CREATE INDEX idx_state_operations_workspace
    ON state_operations(workspace_id, started_at DESC);

-- ------------------------------------------------------------
-- MIGRATION RECORDS
-- ------------------------------------------------------------

CREATE TABLE state_migrations (
    migration_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    workspace_id BIGINT NOT NULL
        REFERENCES workspaces(workspace_id),

    source_backend_id BIGINT NOT NULL
        REFERENCES state_backends(backend_id),

    target_backend_id BIGINT NOT NULL
        REFERENCES state_backends(backend_id),

    source_lineage UUID NOT NULL,

    target_lineage UUID,

    migration_status VARCHAR(30) NOT NULL DEFAULT 'STARTED',

    started_by BIGINT NOT NULL REFERENCES actors(actor_id),

    started_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    completed_at TIMESTAMPTZ,

    CHECK (source_backend_id <> target_backend_id),

    CHECK (migration_status IN (
        'STARTED',
        'VALIDATING',
        'COMPLETED',
        'FAILED'
    ))
);

-- ------------------------------------------------------------
-- AUDIT LOG
-- ------------------------------------------------------------

CREATE TABLE state_audit_log (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    workspace_id BIGINT REFERENCES workspaces(workspace_id),

    actor_id BIGINT REFERENCES actors(actor_id),

    event_type VARCHAR(80) NOT NULL,

    event_detail JSONB NOT NULL DEFAULT '{}'::jsonb,

    occurred_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CHECK (jsonb_typeof(event_detail) = 'object')
);

CREATE INDEX idx_audit_workspace_time
    ON state_audit_log(workspace_id, occurred_at DESC);

CREATE INDEX idx_audit_event_type
    ON state_audit_log(event_type);

-- ------------------------------------------------------------
-- AUDIT TRIGGER
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION audit_workspace_changes()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    target_workspace BIGINT;
    target_actor BIGINT;
BEGIN
    IF TG_OP = 'DELETE' THEN
        target_workspace := OLD.workspace_id;
        target_actor := OLD.created_by;

        INSERT INTO state_audit_log (
            workspace_id,
            actor_id,
            event_type,
            event_detail
        )
        VALUES (
            target_workspace,
            target_actor,
            TG_TABLE_NAME || '_DELETED',
            jsonb_build_object(
                'record_id', OLD.workspace_id
            )
        );

        RETURN OLD;
    END IF;

    target_workspace := NEW.workspace_id;

    IF TG_OP = 'INSERT' THEN
        target_actor := NEW.created_by;
    ELSE
        target_actor := NEW.created_by;
    END IF;

    INSERT INTO state_audit_log (
        workspace_id,
        actor_id,
        event_type,
        event_detail
    )
    VALUES (
        target_workspace,
        target_actor,
        TG_TABLE_NAME || '_' || TG_OP,
        jsonb_build_object(
            'workspace_id', target_workspace
        )
    );

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_resource_audit
AFTER INSERT OR UPDATE OR DELETE
ON managed_resources
FOR EACH ROW
EXECUTE FUNCTION audit_workspace_changes();

-- ------------------------------------------------------------
-- SERIAL CONSISTENCY
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION enforce_state_serial()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    workspace_lineage UUID;
    current_value BIGINT;
BEGIN
    SELECT lineage, current_serial
    INTO workspace_lineage, current_value
    FROM workspaces
    WHERE workspace_id = NEW.workspace_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Workspace does not exist';
    END IF;

    IF NEW.lineage <> workspace_lineage THEN
        RAISE EXCEPTION 'State lineage mismatch';
    END IF;

    IF NEW.serial <> current_value + 1 THEN
        RAISE EXCEPTION
            'Invalid serial. Expected %, received %',
            current_value + 1,
            NEW.serial;
    END IF;

    UPDATE workspaces
    SET current_serial = NEW.serial,
        updated_at = CURRENT_TIMESTAMP
    WHERE workspace_id = NEW.workspace_id;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_state_version_serial
BEFORE INSERT
ON state_versions
FOR EACH ROW
EXECUTE FUNCTION enforce_state_serial();

-- ------------------------------------------------------------
-- ACCESS CONTROL FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION authorize_workspace_operation(
    p_workspace_id BIGINT,
    p_actor_id BIGINT,
    p_operation operation_type
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    member_role actor_role;
    actor_active BOOLEAN;
BEGIN
    SELECT active
    INTO actor_active
    FROM actors
    WHERE actor_id = p_actor_id;

    IF NOT FOUND OR actor_active IS DISTINCT FROM TRUE THEN
        RETURN FALSE;
    END IF;

    SELECT assigned_role
    INTO member_role
    FROM workspace_members
    WHERE workspace_id = p_workspace_id
      AND actor_id = p_actor_id;

    IF NOT FOUND THEN
        RETURN FALSE;
    END IF;

    IF p_operation IN ('PULL', 'PLAN') THEN
        RETURN TRUE;
    END IF;

    RETURN member_role IN (
        'STATE_OPERATOR',
        'ADMINISTRATOR'
    );
END;
$$;

-- ------------------------------------------------------------
-- ACQUIRE LOCK FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION acquire_state_lock(
    p_workspace_id BIGINT,
    p_actor_id BIGINT,
    p_operation operation_type,
    p_lock_message TEXT DEFAULT NULL,
    p_lease_minutes INTEGER DEFAULT 30
)
RETURNS UUID
LANGUAGE plpgsql
AS $$
DECLARE
    new_lock UUID;
BEGIN
    IF p_lease_minutes NOT BETWEEN 1 AND 1440 THEN
        RAISE EXCEPTION 'Invalid lock lease duration';
    END IF;

    IF NOT authorize_workspace_operation(
        p_workspace_id,
        p_actor_id,
        p_operation
    ) THEN
        RAISE EXCEPTION 'Actor is not authorized';
    END IF;

    PERFORM 1
    FROM workspaces
    WHERE workspace_id = p_workspace_id
      AND status = 'ACTIVE'
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Workspace is unavailable';
    END IF;

    -- Expired locks are marked before a new lock is created.
    UPDATE state_locks
    SET lock_status = 'EXPIRED',
        released_at = CURRENT_TIMESTAMP
    WHERE workspace_id = p_workspace_id
      AND lock_status = 'ACQUIRED'
      AND expires_at <= CURRENT_TIMESTAMP;

    INSERT INTO state_locks (
        workspace_id,
        actor_id,
        operation,
        lock_message,
        expires_at
    )
    VALUES (
        p_workspace_id,
        p_actor_id,
        p_operation,
        p_lock_message,
        CURRENT_TIMESTAMP + make_interval(
            mins => p_lease_minutes
        )
    )
    RETURNING lock_id INTO new_lock;

    INSERT INTO state_audit_log (
        workspace_id,
        actor_id,
        event_type,
        event_detail
    )
    VALUES (
        p_workspace_id,
        p_actor_id,
        'LOCK_ACQUIRED',
        jsonb_build_object(
            'lock_id', new_lock,
            'operation', p_operation
        )
    );

    RETURN new_lock;
END;
$$;

-- ------------------------------------------------------------
-- RELEASE LOCK FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION release_state_lock(
    p_lock_id UUID,
    p_actor_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    affected_rows INTEGER;
    target_workspace BIGINT;
BEGIN
    UPDATE state_locks
    SET lock_status = 'RELEASED',
        released_at = CURRENT_TIMESTAMP
    WHERE lock_id = p_lock_id
      AND actor_id = p_actor_id
      AND lock_status = 'ACQUIRED'
    RETURNING workspace_id INTO target_workspace;

    GET DIAGNOSTICS affected_rows = ROW_COUNT;

    IF affected_rows = 0 THEN
        RAISE EXCEPTION
            'Lock not found or ownership verification failed';
    END IF;

    INSERT INTO state_audit_log (
        workspace_id,
        actor_id,
        event_type,
        event_detail
    )
    VALUES (
        target_workspace,
        p_actor_id,
        'LOCK_RELEASED',
        jsonb_build_object('lock_id', p_lock_id)
    );

    RETURN TRUE;
END;
$$;

-- ------------------------------------------------------------
-- RESOURCE REDACTION VIEW
-- ------------------------------------------------------------

CREATE OR REPLACE VIEW resource_inventory AS
SELECT
    r.resource_id,
    w.workspace_name,
    r.resource_address,
    r.resource_type,
    r.provider_name,
    r.status,
    (
        SELECT jsonb_object_agg(
            attribute_key,
            CASE
                WHEN attribute_key = ANY(
                    r.sensitive_attribute_keys
                )
                THEN '"[REDACTED]"'::jsonb
                ELSE attribute_value
            END
        )
        FROM jsonb_each(r.attributes)
        AS attributes(attribute_key, attribute_value)
    ) AS public_attributes,
    r.first_seen_serial,
    r.last_seen_serial
FROM managed_resources r
JOIN workspaces w
    ON w.workspace_id = r.workspace_id;

-- ------------------------------------------------------------
-- WORKSPACE HEALTH VIEW
-- ------------------------------------------------------------

CREATE OR REPLACE VIEW workspace_health AS
SELECT
    w.workspace_id,
    w.workspace_name,
    w.environment,
    w.status,
    w.current_serial,
    w.lineage,
    COUNT(DISTINCT r.resource_id) AS resource_count,
    COUNT(DISTINCT CASE
        WHEN l.lock_status = 'ACQUIRED'
        THEN l.lock_id
    END) AS active_lock_count,
    MAX(v.created_at) AS last_state_version
FROM workspaces w
LEFT JOIN managed_resources r
    ON r.workspace_id = w.workspace_id
LEFT JOIN state_locks l
    ON l.workspace_id = w.workspace_id
LEFT JOIN state_versions v
    ON v.workspace_id = w.workspace_id
GROUP BY
    w.workspace_id,
    w.workspace_name,
    w.environment,
    w.status,
    w.current_serial,
    w.lineage;

-- ------------------------------------------------------------
-- LATEST STATE VERSION FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION get_latest_state_version(
    p_workspace_id BIGINT
)
RETURNS TABLE (
    version_id BIGINT,
    serial BIGINT,
    lineage UUID,
    checksum CHAR(64),
    created_at TIMESTAMPTZ
)
LANGUAGE sql
STABLE
AS $$
    SELECT
        state_version_id,
        state_versions.serial,
        state_versions.lineage,
        state_versions.state_checksum,
        state_versions.created_at
    FROM state_versions
    WHERE workspace_id = p_workspace_id
    ORDER BY serial DESC
    LIMIT 1;
$$;

-- ------------------------------------------------------------
-- WORKSPACE VERSION REGISTRATION PROCEDURE
-- ------------------------------------------------------------

CREATE OR REPLACE PROCEDURE register_state_version(
    p_workspace_id BIGINT,
    p_actor_id BIGINT,
    p_checksum CHAR(64),
    p_object_key TEXT,
    p_terraform_version VARCHAR(40),
    p_resource_count INTEGER,
    p_operation operation_type
)
LANGUAGE plpgsql
AS $$
DECLARE
    current_lineage UUID;
    next_serial BIGINT;
BEGIN
    IF NOT authorize_workspace_operation(
        p_workspace_id,
        p_actor_id,
        p_operation
    ) THEN
        RAISE EXCEPTION 'Actor cannot register state versions';
    END IF;

    IF p_operation NOT IN ('APPLY', 'RESTORE', 'MIGRATE') THEN
        RAISE EXCEPTION 'Invalid version-producing operation';
    END IF;

    IF p_checksum !~ '^[a-fA-F0-9]{64}$' THEN
        RAISE EXCEPTION 'Invalid SHA-256 checksum';
    END IF;

    IF p_resource_count < 0 THEN
        RAISE EXCEPTION 'Resource count cannot be negative';
    END IF;

    IF length(trim(p_object_key)) = 0 THEN
        RAISE EXCEPTION 'Object key is required';
    END IF;

    SELECT lineage, current_serial + 1
    INTO current_lineage, next_serial
    FROM workspaces
    WHERE workspace_id = p_workspace_id
      AND status = 'ACTIVE'
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Workspace is unavailable';
    END IF;

    INSERT INTO state_versions (
        workspace_id,
        serial,
        lineage,
        terraform_version,
        state_checksum,
        encrypted_object_key,
        resource_count,
        operation,
        created_by
    )
    VALUES (
        p_workspace_id,
        next_serial,
        current_lineage,
        p_terraform_version,
        p_checksum,
        p_object_key,
        p_resource_count,
        p_operation,
        p_actor_id
    );

    INSERT INTO state_audit_log (
        workspace_id,
        actor_id,
        event_type,
        event_detail
    )
    VALUES (
        p_workspace_id,
        p_actor_id,
        'STATE_VERSION_CREATED',
        jsonb_build_object(
            'serial', next_serial,
            'operation', p_operation
        )
    );
END;
$$;

-- ------------------------------------------------------------
-- SAMPLE ORGANIZATION
-- ------------------------------------------------------------

INSERT INTO organizations (organization_name)
VALUES ('Atul Infrastructure Engineering');

INSERT INTO actors (
    organization_id,
    username,
    email,
    role
)
VALUES
(
    1,
    'platform-admin',
    'admin@example.org',
    'ADMINISTRATOR'
),
(
    1,
    'developer-01',
    'developer@example.org',
    'STATE_OPERATOR'
),
(
    1,
    'auditor-01',
    'auditor@example.org',
    'AUDITOR'
),
(
    1,
    'readonly-01',
    'readonly@example.org',
    'READ_ONLY'
);

-- ------------------------------------------------------------
-- SAMPLE BACKENDS
-- ------------------------------------------------------------

INSERT INTO state_backends (
    backend_name,
    backend_type,
    endpoint,
    storage_location,
    encryption_enabled,
    versioning_enabled,
    locking_supported
)
VALUES
(
    'development-remote',
    'S3',
    'https://s3.ap-south-1.amazonaws.com',
    's3://infrastructure-state/development',
    TRUE,
    TRUE,
    TRUE
),
(
    'production-remote',
    'S3',
    'https://s3.ap-south-1.amazonaws.com',
    's3://infrastructure-state/production',
    TRUE,
    TRUE,
    TRUE
),
(
    'local-testing',
    'LOCAL',
    NULL,
    './terraform-state/testing',
    TRUE,
    TRUE,
    TRUE
);

-- ------------------------------------------------------------
-- SAMPLE WORKSPACES
-- ------------------------------------------------------------

INSERT INTO workspaces (
    organization_id,
    backend_id,
    workspace_name,
    environment,
    state_key,
    created_by
)
VALUES
(
    1,
    1,
    'development',
    'development',
    'development/terraform.tfstate',
    1
),
(
    1,
    2,
    'production',
    'production',
    'production/terraform.tfstate',
    1
),
(
    1,
    3,
    'testing',
    'testing',
    'testing/terraform.tfstate',
    1
);

-- ------------------------------------------------------------
-- WORKSPACE MEMBERS
-- ------------------------------------------------------------

INSERT INTO workspace_members (
    workspace_id,
    actor_id,
    assigned_role
)
VALUES
(1, 1, 'ADMINISTRATOR'),
(1, 2, 'STATE_OPERATOR'),
(1, 3, 'AUDITOR'),
(1, 4, 'READ_ONLY'),
(2, 1, 'ADMINISTRATOR'),
(2, 2, 'STATE_OPERATOR'),
(2, 3, 'AUDITOR'),
(3, 1, 'ADMINISTRATOR'),
(3, 2, 'STATE_OPERATOR');

-- ------------------------------------------------------------
-- INITIAL STATE VERSIONS
-- ------------------------------------------------------------

INSERT INTO state_versions (
    workspace_id,
    serial,
    lineage,
    terraform_version,
    state_checksum,
    encrypted_object_key,
    resource_count,
    operation,
    created_by
)
SELECT
    workspace_id,
    1,
    lineage,
    '1.10.0',
    repeat('a', 64),
    workspace_name || '/state-1.enc',
    1,
    'APPLY',
    1
FROM workspaces
WHERE workspace_name = 'development';

INSERT INTO state_versions (
    workspace_id,
    serial,
    lineage,
    terraform_version,
    state_checksum,
    encrypted_object_key,
    resource_count,
    operation,
    created_by
)
SELECT
    workspace_id,
    1,
    lineage,
    '1.10.0',
    repeat('b', 64),
    workspace_name || '/state-1.enc',
    0,
    'APPLY',
    1
FROM workspaces
WHERE workspace_name = 'production';

-- ------------------------------------------------------------
-- SAMPLE RESOURCES
-- ------------------------------------------------------------

INSERT INTO managed_resources (
    workspace_id,
    resource_address,
    resource_type,
    resource_name,
    provider_name,
    status,
    attributes,
    sensitive_attribute_keys,
    first_seen_serial,
    last_seen_serial
)
VALUES
(
    1,
    'aws_instance.application',
    'aws_instance',
    'application',
    'aws',
    'ACTIVE',
    '{
        "id": "i-123456",
        "instance_type": "t3.medium",
        "region": "ap-south-1",
        "private_ip": "10.0.1.20",
        "password": "confidential-value"
    }'::jsonb,
    ARRAY['password'],
    1,
    1
),
(
    1,
    'aws_s3_bucket.application',
    'aws_s3_bucket',
    'application',
    'aws',
    'ACTIVE',
    '{
        "bucket": "application-development",
        "region": "ap-south-1",
        "versioning": true
    }'::jsonb,
    ARRAY[]::text[],
    1,
    1
),
(
    1,
    'aws_instance.old_worker',
    'aws_instance',
    'old_worker',
    'aws',
    'TAINTED',
    '{
        "id": "i-654321",
        "instance_type": "t3.small"
    }'::jsonb,
    ARRAY[]::text[],
    1,
    1
);

-- ------------------------------------------------------------
-- SAMPLE SNAPSHOT
-- ------------------------------------------------------------

INSERT INTO state_snapshots (
    workspace_id,
    state_version_id,
    snapshot_status,
    checksum,
    encrypted_backup_key,
    created_by,
    retention_until
)
SELECT
    w.workspace_id,
    v.state_version_id,
    'VALID',
    v.state_checksum,
    'backups/development/state-1.enc',
    1,
    CURRENT_TIMESTAMP + INTERVAL '90 days'
FROM workspaces w
JOIN state_versions v
    ON v.workspace_id = w.workspace_id
WHERE w.workspace_name = 'development'
  AND v.serial = 1;

-- ------------------------------------------------------------
-- SAMPLE OPERATION HISTORY
-- ------------------------------------------------------------

INSERT INTO state_operations (
    workspace_id,
    actor_id,
    operation,
    completed_at,
    success,
    source_serial,
    resulting_serial
)
VALUES
(
    1,
    2,
    'PLAN',
    CURRENT_TIMESTAMP,
    TRUE,
    1,
    1
),
(
    1,
    2,
    'APPLY',
    CURRENT_TIMESTAMP,
    TRUE,
    0,
    1
),
(
    2,
    2,
    'PLAN',
    CURRENT_TIMESTAMP,
    TRUE,
    1,
    1
),
(
    3,
    2,
    'APPLY',
    CURRENT_TIMESTAMP,
    FALSE,
    0,
    NULL
);

-- ------------------------------------------------------------
-- TRANSACTION: LOCK AND REGISTER A NEW STATE VERSION
-- ------------------------------------------------------------

DO $$
DECLARE
    acquired_lock UUID;
BEGIN
    acquired_lock := acquire_state_lock(
        1,
        2,
        'APPLY',
        'Development infrastructure deployment',
        30
    );

    CALL register_state_version(
        1,
        2,
        repeat('c', 64)::CHAR(64),
        'development/state-2.enc',
        '1.10.0',
        3,
        'APPLY'
    );

    PERFORM release_state_lock(acquired_lock, 2);

EXCEPTION
    WHEN OTHERS THEN
        RAISE;
END;
$$;

COMMIT;

-- ------------------------------------------------------------
-- RETRIEVAL
-- ------------------------------------------------------------

SELECT
    workspace_name,
    environment,
    current_serial,
    lineage,
    status
FROM terraform_governance.workspaces
ORDER BY workspace_id;

-- ------------------------------------------------------------
-- RESOURCE INVENTORY WITH REDACTION
-- ------------------------------------------------------------

SELECT *
FROM terraform_governance.resource_inventory
ORDER BY workspace_name, resource_address;

-- ------------------------------------------------------------
-- STATE VERSION HISTORY
-- ------------------------------------------------------------

SELECT
    w.workspace_name,
    v.serial,
    v.lineage,
    v.operation,
    v.terraform_version,
    v.resource_count,
    v.created_at
FROM terraform_governance.state_versions v
JOIN terraform_governance.workspaces w
    ON w.workspace_id = v.workspace_id
ORDER BY w.workspace_name, v.serial;

-- ------------------------------------------------------------
-- LATEST STATE VERSION
-- ------------------------------------------------------------

SELECT *
FROM terraform_governance.get_latest_state_version(1);

-- ------------------------------------------------------------
-- AGGREGATION AND WORKSPACE HEALTH
-- ------------------------------------------------------------

SELECT *
FROM terraform_governance.workspace_health
ORDER BY workspace_name;

-- ------------------------------------------------------------
-- STATE LOCK INSPECTION
-- ------------------------------------------------------------

SELECT
    l.lock_id,
    w.workspace_name,
    a.username,
    l.operation,
    l.lock_status,
    l.acquired_at,
    l.expires_at,
    l.released_at
FROM terraform_governance.state_locks l
JOIN terraform_governance.workspaces w
    ON w.workspace_id = l.workspace_id
JOIN terraform_governance.actors a
    ON a.actor_id = l.actor_id
ORDER BY l.acquired_at DESC;

-- ------------------------------------------------------------
-- VALIDATION: CHECK WORKSPACE SERIAL CONSISTENCY
-- ------------------------------------------------------------

SELECT
    w.workspace_name,
    w.current_serial,
    COALESCE(MAX(v.serial), 0) AS latest_recorded_serial,
    CASE
        WHEN w.current_serial = COALESCE(MAX(v.serial), 0)
        THEN 'CONSISTENT'
        ELSE 'INCONSISTENT'
    END AS integrity_status
FROM terraform_governance.workspaces w
LEFT JOIN terraform_governance.state_versions v
    ON v.workspace_id = w.workspace_id
GROUP BY
    w.workspace_id,
    w.workspace_name,
    w.current_serial;

-- ------------------------------------------------------------
-- VALIDATION: FIND RESOURCES WITH STALE STATE REFERENCES
-- ------------------------------------------------------------

SELECT
    w.workspace_name,
    r.resource_address,
    r.last_seen_serial,
    w.current_serial
FROM terraform_governance.managed_resources r
JOIN terraform_governance.workspaces w
    ON w.workspace_id = r.workspace_id
WHERE r.last_seen_serial < w.current_serial;

-- ------------------------------------------------------------
-- VALIDATION: DETECT EXPIRED ACTIVE LOCKS
-- ------------------------------------------------------------

SELECT
    lock_id,
    workspace_id,
    actor_id,
    expires_at
FROM terraform_governance.state_locks
WHERE lock_status = 'ACQUIRED'
  AND expires_at <= CURRENT_TIMESTAMP;

-- ------------------------------------------------------------
-- VALIDATION: IDENTIFY WORKSPACES WITHOUT SNAPSHOTS
-- ------------------------------------------------------------

SELECT
    w.workspace_id,
    w.workspace_name
FROM terraform_governance.workspaces w
LEFT JOIN terraform_governance.state_snapshots s
    ON s.workspace_id = w.workspace_id
   AND s.snapshot_status IN ('VALID', 'RETAINED')
WHERE s.snapshot_id IS NULL;

-- ------------------------------------------------------------
-- AGGREGATION: RESOURCE TYPES
-- ------------------------------------------------------------

SELECT
    w.workspace_name,
    r.provider_name,
    r.resource_type,
    COUNT(*) AS total_resources,
    COUNT(*) FILTER (
        WHERE r.status = 'TAINTED'
    ) AS tainted_resources
FROM terraform_governance.managed_resources r
JOIN terraform_governance.workspaces w
    ON w.workspace_id = r.workspace_id
GROUP BY
    w.workspace_name,
    r.provider_name,
    r.resource_type
ORDER BY
    w.workspace_name,
    total_resources DESC;

-- ------------------------------------------------------------
-- REPORTING: OPERATION SUCCESS RATES
-- ------------------------------------------------------------

SELECT
    w.workspace_name,
    o.operation,
    COUNT(*) AS total_operations,
    COUNT(*) FILTER (WHERE o.success = TRUE) AS successful,
    COUNT(*) FILTER (WHERE o.success = FALSE) AS failed,
    ROUND(
        100.0 * COUNT(*) FILTER (WHERE o.success = TRUE)
        / NULLIF(COUNT(*), 0),
        2
    ) AS success_percentage
FROM terraform_governance.state_operations o
JOIN terraform_governance.workspaces w
    ON w.workspace_id = o.workspace_id
GROUP BY
    w.workspace_name,
    o.operation
ORDER BY
    w.workspace_name,
    o.operation;

-- ------------------------------------------------------------
-- REPORTING: AUDIT HISTORY
-- ------------------------------------------------------------

SELECT
    w.workspace_name,
    a.username,
    l.event_type,
    l.event_detail,
    l.occurred_at
FROM terraform_governance.state_audit_log l
LEFT JOIN terraform_governance.workspaces w
    ON w.workspace_id = l.workspace_id
LEFT JOIN terraform_governance.actors a
    ON a.actor_id = l.actor_id
ORDER BY l.occurred_at DESC;

-- ------------------------------------------------------------
-- COLLABORATION: WORKSPACE MEMBERSHIP
-- ------------------------------------------------------------

SELECT
    w.workspace_name,
    a.username,
    m.assigned_role,
    a.active
FROM terraform_governance.workspace_members m
JOIN terraform_governance.workspaces w
    ON w.workspace_id = m.workspace_id
JOIN terraform_governance.actors a
    ON a.actor_id = m.actor_id
ORDER BY w.workspace_name, a.username;

-- ------------------------------------------------------------
-- QUERY: DETERMINE WHETHER AN ACTOR CAN APPLY
-- ------------------------------------------------------------

SELECT
    a.username,
    w.workspace_name,
    terraform_governance.authorize_workspace_operation(
        w.workspace_id,
        a.actor_id,
        'APPLY'
    ) AS can_apply
FROM terraform_governance.actors a
CROSS JOIN terraform_governance.workspaces w
WHERE w.workspace_name = 'development'
ORDER BY a.username;

-- ------------------------------------------------------------
-- QUERY: STATE SNAPSHOT RETENTION
-- ------------------------------------------------------------

SELECT
    w.workspace_name,
    s.snapshot_id,
    s.snapshot_status,
    s.created_at,
    s.retention_until,
    CASE
        WHEN s.retention_until IS NULL THEN 'NO EXPIRY'
        WHEN s.retention_until < CURRENT_TIMESTAMP THEN 'EXPIRED'
        ELSE 'RETAINED'
    END AS retention_state
FROM terraform_governance.state_snapshots s
JOIN terraform_governance.workspaces w
    ON w.workspace_id = s.workspace_id
ORDER BY s.created_at DESC;

-- ------------------------------------------------------------
-- OPERATIONAL NOTE
--
-- State payloads are stored as encrypted objects outside the
-- relational database. The database stores metadata, checksums,
-- object keys, identities, access records and version history.
--
-- Production deployment must additionally implement:
-- - Cloud IAM and least-privilege access.
-- - KMS-managed encryption keys.
-- - Object versioning and retention policies.
-- - Distributed locking or backend-native conditional writes.
-- - Secure lock expiration and recovery.
-- - Encrypted transport.
-- - Backup restoration testing.
-- - Restricted database roles and function execution grants.
-- - A Terraform-compatible state codec.
--
-- PostgreSQL transactions protect metadata consistency.
-- They do not automatically create an atomic transaction spanning
-- PostgreSQL and an external object-storage service.
-- ------------------------------------------------------------
