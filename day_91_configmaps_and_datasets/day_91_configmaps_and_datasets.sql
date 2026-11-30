-- ============================================================
-- CONFIGMAPS AND SECRETS
-- PostgreSQL Configuration Management and Governance Database
--
-- Demonstrates:
--   1. Namespaces and repositories
--   2. ConfigMap resources
--   3. Secret resources
--   4. Configuration key-value storage
--   5. Environment-variable mappings
--   6. Resource versioning
--   7. Role-based access control
--   8. Secret rotation
--   9. Configuration validation
--  10. Audit logging
--  11. Runtime configuration snapshots
--  12. Configuration reporting
--
-- Execute using PostgreSQL 15 or later.
--
-- IMPORTANT:
-- This database demonstrates configuration metadata and workflow.
-- Secret values are not encrypted by this demonstration schema.
-- Production deployments must use encryption, restricted database
-- roles, external secret management and secure key management.
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS configuration;

SET search_path TO configuration, public;

-- ------------------------------------------------------------
-- 1. ENUM TYPES
-- ------------------------------------------------------------

CREATE TYPE resource_type AS ENUM (
    'CONFIG_MAP',
    'SECRET'
);

CREATE TYPE resource_status AS ENUM (
    'ACTIVE',
    'DELETED'
);

CREATE TYPE permission_type AS ENUM (
    'READ',
    'WRITE',
    'DELETE'
);

CREATE TYPE configuration_status AS ENUM (
    'VALID',
    'INVALID',
    'PENDING'
);

CREATE TYPE audit_operation AS ENUM (
    'CREATE',
    'READ',
    'UPDATE',
    'DELETE',
    'ROTATE',
    'LOAD',
    'VALIDATE'
);

-- ------------------------------------------------------------
-- 2. NAMESPACES
-- ------------------------------------------------------------

CREATE TABLE namespaces (
    namespace_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_name VARCHAR(63) NOT NULL UNIQUE,
    description TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_namespace_name CHECK (
        namespace_name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
    )
);

-- ------------------------------------------------------------
-- 3. IDENTITIES AND ROLES
-- ------------------------------------------------------------

CREATE TABLE identities (
    identity_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    identity_name VARCHAR(120) NOT NULL UNIQUE,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE identity_permissions (
    permission_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    identity_id BIGINT NOT NULL
        REFERENCES identities(identity_id),

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id),

    resource_type resource_type NOT NULL,

    permission permission_type NOT NULL,

    UNIQUE (
        identity_id,
        namespace_id,
        resource_type,
        permission
    )
);

-- ------------------------------------------------------------
-- 4. CONFIGURATION RESOURCES
-- ------------------------------------------------------------

CREATE TABLE configuration_resources (
    resource_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id),

    resource_name VARCHAR(253) NOT NULL,

    resource_type resource_type NOT NULL,

    immutable BOOLEAN NOT NULL DEFAULT FALSE,

    current_version INTEGER NOT NULL DEFAULT 1,

    status resource_status NOT NULL DEFAULT 'ACTIVE',

    labels JSONB NOT NULL DEFAULT '{}'::JSONB,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_resource_name CHECK (
        resource_name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
    ),

    CONSTRAINT positive_resource_version CHECK (
        current_version >= 1
    ),

    CONSTRAINT unique_resource_name
        UNIQUE (namespace_id, resource_name)
);

CREATE INDEX idx_configuration_resources_namespace_type
ON configuration_resources(namespace_id, resource_type)
WHERE status = 'ACTIVE';

CREATE INDEX idx_configuration_resources_labels
ON configuration_resources USING GIN(labels);

-- ------------------------------------------------------------
-- 5. CONFIGURATION RESOURCE VERSIONS
-- ------------------------------------------------------------

CREATE TABLE configuration_versions (
    version_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    resource_id BIGINT NOT NULL
        REFERENCES configuration_resources(resource_id),

    version_number INTEGER NOT NULL,

    change_reason TEXT,

    created_by BIGINT NOT NULL
        REFERENCES identities(identity_id),

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE(resource_id, version_number),

    CONSTRAINT valid_version_number CHECK (
        version_number > 0
    )
);

-- ------------------------------------------------------------
-- 6. CONFIGURATION KEY-VALUE DATA
-- ------------------------------------------------------------

CREATE TABLE configuration_entries (
    entry_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    version_id BIGINT NOT NULL
        REFERENCES configuration_versions(version_id)
        ON DELETE CASCADE,

    configuration_key VARCHAR(253) NOT NULL,

    configuration_value TEXT NOT NULL,

    is_sensitive BOOLEAN NOT NULL DEFAULT FALSE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_configuration_key CHECK (
        configuration_key ~ '^[A-Za-z_][A-Za-z0-9_]*$'
    ),

    UNIQUE(version_id, configuration_key)
);

CREATE INDEX idx_configuration_entries_key
ON configuration_entries(configuration_key);

CREATE INDEX idx_configuration_entries_version
ON configuration_entries(version_id);

-- ------------------------------------------------------------
-- 7. ENVIRONMENT VARIABLE MAPPINGS
-- ------------------------------------------------------------

CREATE TABLE environment_mappings (
    mapping_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    resource_id BIGINT NOT NULL
        REFERENCES configuration_resources(resource_id),

    version_id BIGINT NOT NULL
        REFERENCES configuration_versions(version_id),

    environment_name VARCHAR(63) NOT NULL,

    configuration_key VARCHAR(253) NOT NULL,

    target_variable VARCHAR(253) NOT NULL,

    required BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_environment_name CHECK (
        environment_name ~ '^[A-Za-z0-9_-]+$'
    ),

    CONSTRAINT valid_target_variable CHECK (
        target_variable ~ '^[A-Za-z_][A-Za-z0-9_]*$'
    ),

    UNIQUE (
        resource_id,
        environment_name,
        target_variable
    )
);

CREATE INDEX idx_environment_mappings_environment
ON environment_mappings(environment_name, target_variable);

-- ------------------------------------------------------------
-- 8. AUDIT EVENTS
-- ------------------------------------------------------------

CREATE TABLE configuration_audit (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    identity_id BIGINT
        REFERENCES identities(identity_id),

    resource_id BIGINT
        REFERENCES configuration_resources(resource_id),

    operation audit_operation NOT NULL,

    result VARCHAR(30) NOT NULL,

    details JSONB NOT NULL DEFAULT '{}'::JSONB,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX idx_configuration_audit_resource_time
ON configuration_audit(resource_id, created_at DESC);

-- ------------------------------------------------------------
-- 9. APPLICATION CONFIGURATION SNAPSHOTS
-- ------------------------------------------------------------

CREATE TABLE application_snapshots (
    snapshot_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_name VARCHAR(120) NOT NULL,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id),

    environment_name VARCHAR(63) NOT NULL,

    config_map_resource_id BIGINT
        REFERENCES configuration_resources(resource_id),

    secret_resource_id BIGINT
        REFERENCES configuration_resources(resource_id),

    config_map_version INTEGER,

    secret_version INTEGER,

    validation_status configuration_status NOT NULL DEFAULT 'PENDING',

    validation_message TEXT,

    loaded_at TIMESTAMPTZ,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX idx_application_snapshots_lookup
ON application_snapshots(
    application_name,
    environment_name,
    created_at DESC
);

-- ------------------------------------------------------------
-- 10. RESOURCE UPDATE TRIGGER
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION update_resource_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := CURRENT_TIMESTAMP;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_resource_timestamp
BEFORE UPDATE ON configuration_resources
FOR EACH ROW
EXECUTE FUNCTION update_resource_timestamp();

-- ------------------------------------------------------------
-- 11. IMMUTABLE RESOURCE ENFORCEMENT
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION prevent_immutable_resource_update()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    resource_is_immutable BOOLEAN;
BEGIN
    SELECT immutable
    INTO resource_is_immutable
    FROM configuration_resources
    WHERE resource_id = OLD.resource_id
    FOR UPDATE;

    IF resource_is_immutable THEN
        RAISE EXCEPTION
            'Cannot modify entries of immutable resource %',
            OLD.resource_id;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_immutable_entry_update
BEFORE UPDATE OR DELETE ON configuration_entries
FOR EACH ROW
EXECUTE FUNCTION prevent_immutable_resource_update();

-- ------------------------------------------------------------
-- 12. VERSION VALIDATION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_entry_version()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    resource_kind resource_type;
BEGIN
    SELECT r.resource_type
    INTO resource_kind
    FROM configuration_versions v
    JOIN configuration_resources r
      ON r.resource_id = v.resource_id
    WHERE v.version_id = NEW.version_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Configuration version does not exist.';
    END IF;

    IF resource_kind = 'SECRET' AND NOT NEW.is_sensitive THEN
        RAISE EXCEPTION
            'Every entry belonging to a Secret must be marked sensitive.';
    END IF;

    IF resource_kind = 'CONFIG_MAP' AND NEW.is_sensitive THEN
        RAISE EXCEPTION
            'Sensitive values must not be stored in ConfigMaps.';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_entry_version
BEFORE INSERT OR UPDATE ON configuration_entries
FOR EACH ROW
EXECUTE FUNCTION validate_entry_version();

-- ------------------------------------------------------------
-- 13. RESOURCE CREATION FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION create_configuration_resource(
    p_namespace VARCHAR,
    p_name VARCHAR,
    p_type resource_type,
    p_creator BIGINT,
    p_data JSONB,
    p_immutable BOOLEAN DEFAULT FALSE
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_namespace_id BIGINT;
    v_resource_id BIGINT;
    v_version_id BIGINT;
    v_key TEXT;
    v_value TEXT;
BEGIN
    SELECT namespace_id
    INTO v_namespace_id
    FROM namespaces
    WHERE namespace_name = p_namespace;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Namespace % does not exist.', p_namespace;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM identities
        WHERE identity_id = p_creator
          AND is_active
    ) THEN
        RAISE EXCEPTION 'Creator is not active.';
    END IF;

    IF p_data IS NULL
       OR jsonb_typeof(p_data) <> 'object'
       OR p_data = '{}'::JSONB THEN
        RAISE EXCEPTION 'Configuration data must be a nonempty JSON object.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM jsonb_each(p_data)
        WHERE jsonb_typeof(value) <> 'string'
    ) THEN
        RAISE EXCEPTION 'All configuration values must be JSON strings.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM jsonb_object_keys(p_data) AS keys(key)
        WHERE key !~ '^[A-Za-z_][A-Za-z0-9_]*$'
    ) THEN
        RAISE EXCEPTION 'Invalid configuration key.';
    END IF;

    IF p_type = 'SECRET'
       AND p_data = '{}'::JSONB THEN
        RAISE EXCEPTION 'Secret cannot be empty.';
    END IF;

    INSERT INTO configuration_resources (
        namespace_id,
        resource_name,
        resource_type,
        immutable
    )
    VALUES (
        v_namespace_id,
        p_name,
        p_type,
        p_immutable
    )
    RETURNING resource_id INTO v_resource_id;

    INSERT INTO configuration_versions (
        resource_id,
        version_number,
        change_reason,
        created_by
    )
    VALUES (
        v_resource_id,
        1,
        'Initial configuration',
        p_creator
    )
    RETURNING version_id INTO v_version_id;

    FOR v_key, v_value IN
        SELECT key, value #>> '{}'
        FROM jsonb_each(p_data)
    LOOP
        INSERT INTO configuration_entries (
            version_id,
            configuration_key,
            configuration_value,
            is_sensitive
        )
        VALUES (
            v_version_id,
            v_key,
            v_value,
            p_type = 'SECRET'
        );
    END LOOP;

    INSERT INTO configuration_audit (
        identity_id,
        resource_id,
        operation,
        result,
        details
    )
    VALUES (
        p_creator,
        v_resource_id,
        'CREATE',
        'SUCCESS',
        jsonb_build_object(
            'resource_type', p_type,
            'version', 1
        )
    );

    RETURN v_resource_id;
END;
$$;

-- ------------------------------------------------------------
-- 14. RESOURCE UPDATE FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION update_configuration_resource(
    p_resource_id BIGINT,
    p_creator BIGINT,
    p_data JSONB,
    p_reason TEXT
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_resource configuration_resources%ROWTYPE;
    v_version_id BIGINT;
    v_new_version INTEGER;
    v_key TEXT;
    v_value TEXT;
BEGIN
    SELECT *
    INTO v_resource
    FROM configuration_resources
    WHERE resource_id = p_resource_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Configuration resource does not exist.';
    END IF;

    IF v_resource.status <> 'ACTIVE' THEN
        RAISE EXCEPTION 'Deleted resource cannot be updated.';
    END IF;

    IF v_resource.immutable THEN
        RAISE EXCEPTION 'Immutable resource cannot be updated.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM identities
        WHERE identity_id = p_creator
          AND is_active
    ) THEN
        RAISE EXCEPTION 'Creator is not active.';
    END IF;

    IF p_data IS NULL
       OR jsonb_typeof(p_data) <> 'object'
       OR p_data = '{}'::JSONB THEN
        RAISE EXCEPTION 'Updated configuration must be a nonempty object.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM jsonb_each(p_data)
        WHERE jsonb_typeof(value) <> 'string'
    ) THEN
        RAISE EXCEPTION 'All values must be JSON strings.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM jsonb_object_keys(p_data) AS keys(key)
        WHERE key !~ '^[A-Za-z_][A-Za-z0-9_]*$'
    ) THEN
        RAISE EXCEPTION 'Invalid configuration key.';
    END IF;

    IF v_resource.resource_type = 'SECRET'
       AND EXISTS (
           SELECT 1
           FROM jsonb_each(p_data)
           WHERE value #>> '{}' = ''
       ) THEN
        RAISE EXCEPTION 'Secret values cannot be empty.';
    END IF;

    v_new_version := v_resource.current_version + 1;

    INSERT INTO configuration_versions (
        resource_id,
        version_number,
        change_reason,
        created_by
    )
    VALUES (
        p_resource_id,
        v_new_version,
        p_reason,
        p_creator
    )
    RETURNING version_id INTO v_version_id;

    FOR v_key, v_value IN
        SELECT key, value #>> '{}'
        FROM jsonb_each(p_data)
    LOOP
        INSERT INTO configuration_entries (
            version_id,
            configuration_key,
            configuration_value,
            is_sensitive
        )
        VALUES (
            v_version_id,
            v_key,
            v_value,
            v_resource.resource_type = 'SECRET'
        );
    END LOOP;

    UPDATE configuration_resources
    SET current_version = v_new_version
    WHERE resource_id = p_resource_id;

    INSERT INTO configuration_audit (
        identity_id,
        resource_id,
        operation,
        result,
        details
    )
    VALUES (
        p_creator,
        p_resource_id,
        CASE
            WHEN v_resource.resource_type = 'SECRET'
            THEN 'ROTATE'::audit_operation
            ELSE 'UPDATE'::audit_operation
        END,
        'SUCCESS',
        jsonb_build_object(
            'version', v_new_version,
            'reason', p_reason
        )
    );

    RETURN v_new_version;
END;
$$;

-- ------------------------------------------------------------
-- 15. CONFIGURATION VALIDATION FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_application_configuration(
    p_config_map_id BIGINT,
    p_secret_id BIGINT
)
RETURNS TABLE (
    valid BOOLEAN,
    validation_message TEXT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_configuration JSONB := '{}'::JSONB;
    v_map_type resource_type;
    v_secret_type resource_type;
    v_port INTEGER;
    v_key TEXT;
BEGIN
    SELECT resource_type
    INTO v_map_type
    FROM configuration_resources
    WHERE resource_id = p_config_map_id
      AND status = 'ACTIVE';

    IF NOT FOUND OR v_map_type <> 'CONFIG_MAP' THEN
        RETURN QUERY
        SELECT FALSE, 'Active ConfigMap not found.'::TEXT;
        RETURN;
    END IF;

    SELECT resource_type
    INTO v_secret_type
    FROM configuration_resources
    WHERE resource_id = p_secret_id
      AND status = 'ACTIVE';

    IF NOT FOUND OR v_secret_type <> 'SECRET' THEN
        RETURN QUERY
        SELECT FALSE, 'Active Secret not found.'::TEXT;
        RETURN;
    END IF;

    -- Combine only the current versions of the two resources.
    SELECT COALESCE(
        jsonb_object_agg(
            e.configuration_key,
            e.configuration_value
        ),
        '{}'::JSONB
    )
    INTO v_configuration
    FROM configuration_resources r
    JOIN configuration_versions v
      ON v.resource_id = r.resource_id
     AND v.version_number = r.current_version
    JOIN configuration_entries e
      ON e.version_id = v.version_id
    WHERE r.resource_id IN (
        p_config_map_id,
        p_secret_id
    );

    FOR v_key IN
        SELECT unnest(
            ARRAY[
                'APP_PORT',
                'DATABASE_HOST',
                'DATABASE_NAME',
                'DATABASE_PASSWORD'
            ]
        )
    LOOP
        IF NOT v_configuration ? v_key
           OR v_configuration ->> v_key = '' THEN
            RETURN QUERY
            SELECT FALSE,
                ('Missing required setting: ' || v_key)::TEXT;
            RETURN;
        END IF;
    END LOOP;

    BEGIN
        v_port := (v_configuration ->> 'APP_PORT')::INTEGER;
    EXCEPTION WHEN OTHERS THEN
        RETURN QUERY
        SELECT FALSE, 'APP_PORT must be an integer.'::TEXT;
        RETURN;
    END;

    IF v_port < 1 OR v_port > 65535 THEN
        RETURN QUERY
        SELECT FALSE, 'APP_PORT is outside valid range.'::TEXT;
        RETURN;
    END IF;

    IF length(v_configuration ->> 'DATABASE_PASSWORD') < 16 THEN
        RETURN QUERY
        SELECT FALSE, 'DATABASE_PASSWORD is too short.'::TEXT;
        RETURN;
    END IF;

    RETURN QUERY
    SELECT TRUE, 'Configuration validation passed.'::TEXT;
END;
$$;

-- ------------------------------------------------------------
-- 16. CONFIGURATION SNAPSHOT FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION load_application_configuration(
    p_application VARCHAR,
    p_namespace VARCHAR,
    p_environment VARCHAR,
    p_config_map_id BIGINT,
    p_secret_id BIGINT
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_namespace_id BIGINT;
    v_map_version INTEGER;
    v_secret_version INTEGER;
    v_valid BOOLEAN;
    v_message TEXT;
    v_snapshot_id BIGINT;
BEGIN
    SELECT namespace_id
    INTO v_namespace_id
    FROM namespaces
    WHERE namespace_name = p_namespace;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Namespace not found.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM configuration_resources
        WHERE resource_id = p_config_map_id
          AND namespace_id = v_namespace_id
          AND resource_type = 'CONFIG_MAP'
          AND status = 'ACTIVE'
    ) THEN
        RAISE EXCEPTION 'ConfigMap does not belong to namespace.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM configuration_resources
        WHERE resource_id = p_secret_id
          AND namespace_id = v_namespace_id
          AND resource_type = 'SECRET'
          AND status = 'ACTIVE'
    ) THEN
        RAISE EXCEPTION 'Secret does not belong to namespace.';
    END IF;

    SELECT valid, validation_message
    INTO v_valid, v_message
    FROM validate_application_configuration(
        p_config_map_id,
        p_secret_id
    );

    SELECT current_version
    INTO v_map_version
    FROM configuration_resources
    WHERE resource_id = p_config_map_id;

    SELECT current_version
    INTO v_secret_version
    FROM configuration_resources
    WHERE resource_id = p_secret_id;

    INSERT INTO application_snapshots (
        application_name,
        namespace_id,
        environment_name,
        config_map_resource_id,
        secret_resource_id,
        config_map_version,
        secret_version,
        validation_status,
        validation_message,
        loaded_at
    )
    VALUES (
        p_application,
        v_namespace_id,
        p_environment,
        p_config_map_id,
        p_secret_id,
        v_map_version,
        v_secret_version,
        CASE
            WHEN v_valid THEN 'VALID'::configuration_status
            ELSE 'INVALID'::configuration_status
        END,
        v_message,
        CASE WHEN v_valid THEN CURRENT_TIMESTAMP ELSE NULL END
    )
    RETURNING snapshot_id INTO v_snapshot_id;

    RETURN v_snapshot_id;
END;
$$;

-- ------------------------------------------------------------
-- 17. SECURE METADATA VIEW
-- ------------------------------------------------------------

CREATE VIEW configuration_resource_report AS
SELECT
    r.resource_id,
    n.namespace_name,
    r.resource_name,
    r.resource_type,
    r.current_version,
    r.immutable,
    r.status,
    COUNT(e.entry_id) AS configuration_key_count,
    COUNT(e.entry_id) FILTER (
        WHERE e.is_sensitive
    ) AS sensitive_key_count,
    r.created_at,
    r.updated_at
FROM configuration_resources r
JOIN namespaces n
  ON n.namespace_id = r.namespace_id
LEFT JOIN configuration_versions v
  ON v.resource_id = r.resource_id
 AND v.version_number = r.current_version
LEFT JOIN configuration_entries e
  ON e.version_id = v.version_id
GROUP BY
    r.resource_id,
    n.namespace_name,
    r.resource_name,
    r.resource_type,
    r.current_version,
    r.immutable,
    r.status,
    r.created_at,
    r.updated_at;

-- ------------------------------------------------------------
-- 18. CURRENT CONFIGURATION KEY REPORT
-- Sensitive values are deliberately excluded.
-- ------------------------------------------------------------

CREATE VIEW current_configuration_keys AS
SELECT
    r.resource_id,
    r.resource_name,
    r.resource_type,
    v.version_number,
    e.configuration_key,
    e.is_sensitive,
    CASE
        WHEN e.is_sensitive THEN '***REDACTED***'
        ELSE e.configuration_value
    END AS displayed_value
FROM configuration_resources r
JOIN configuration_versions v
  ON v.resource_id = r.resource_id
 AND v.version_number = r.current_version
JOIN configuration_entries e
  ON e.version_id = v.version_id
WHERE r.status = 'ACTIVE';

-- ------------------------------------------------------------
-- 19. SAMPLE DATA
-- ------------------------------------------------------------

INSERT INTO namespaces(namespace_name, description)
VALUES
    ('production', 'Production workloads'),
    ('staging', 'Staging workloads'),
    ('development', 'Development workloads');

INSERT INTO identities(identity_name)
VALUES
    ('platform-admin'),
    ('orders-service'),
    ('unauthorized-user');

INSERT INTO identity_permissions (
    identity_id,
    namespace_id,
    resource_type,
    permission
)
SELECT
    i.identity_id,
    n.namespace_id,
    t.resource_type,
    p.permission
FROM identities i
CROSS JOIN namespaces n
CROSS JOIN (
    VALUES
        ('CONFIG_MAP'::resource_type),
        ('SECRET'::resource_type)
) AS t(resource_type)
CROSS JOIN (
    VALUES
        ('READ'::permission_type),
        ('WRITE'::permission_type),
        ('DELETE'::permission_type)
) AS p(permission)
WHERE i.identity_name = 'platform-admin'
  AND n.namespace_name = 'production';

INSERT INTO identity_permissions (
    identity_id,
    namespace_id,
    resource_type,
    permission
)
SELECT
    i.identity_id,
    n.namespace_id,
    'CONFIG_MAP'::resource_type,
    'READ'::permission_type
FROM identities i
CROSS JOIN namespaces n
WHERE i.identity_name = 'orders-service'
  AND n.namespace_name = 'production';

INSERT INTO identity_permissions (
    identity_id,
    namespace_id,
    resource_type,
    permission
)
SELECT
    i.identity_id,
    n.namespace_id,
    'SECRET'::resource_type,
    'READ'::permission_type
FROM identities i
CROSS JOIN namespaces n
WHERE i.identity_name = 'orders-service'
  AND n.namespace_name = 'production';

-- ------------------------------------------------------------
-- 20. CREATE CONFIGMAP AND SECRET
-- ------------------------------------------------------------

DO $$
DECLARE
    v_admin BIGINT;
BEGIN
    SELECT identity_id
    INTO v_admin
    FROM identities
    WHERE identity_name = 'platform-admin';

    PERFORM create_configuration_resource(
        'production',
        'orders-config',
        'CONFIG_MAP',
        v_admin,
        '{
            "APP_PORT": "8080",
            "DATABASE_HOST": "postgres.internal",
            "DATABASE_NAME": "orders",
            "LOG_LEVEL": "INFO",
            "CACHE_ENABLED": "true"
        }'::JSONB
    );

    PERFORM create_configuration_resource(
        'production',
        'orders-secret',
        'SECRET',
        v_admin,
        '{
            "DATABASE_USER": "orders_service",
            "DATABASE_PASSWORD": "Initial-Orders-Password-2026"
        }'::JSONB
    );

    PERFORM create_configuration_resource(
        'production',
        'immutable-runtime-config',
        'CONFIG_MAP',
        v_admin,
        '{
            "APP_PORT": "8443",
            "LOG_LEVEL": "WARNING"
        }'::JSONB,
        TRUE
    );

    PERFORM create_configuration_resource(
        'staging',
        'orders-config',
        'CONFIG_MAP',
        v_admin,
        '{
            "APP_PORT": "8080",
            "DATABASE_HOST": "staging-postgres.internal",
            "DATABASE_NAME": "orders_staging"
        }'::JSONB
    );
END;
$$;

-- ------------------------------------------------------------
-- 21. ENVIRONMENT MAPPINGS
-- ------------------------------------------------------------

INSERT INTO environment_mappings (
    resource_id,
    version_id,
    environment_name,
    configuration_key,
    target_variable,
    required
)
SELECT
    r.resource_id,
    v.version_id,
    'production',
    e.configuration_key,
    e.configuration_key,
    TRUE
FROM configuration_resources r
JOIN configuration_versions v
  ON v.resource_id = r.resource_id
 AND v.version_number = r.current_version
JOIN configuration_entries e
  ON e.version_id = v.version_id
WHERE r.resource_name = 'orders-config'
  AND r.resource_type = 'CONFIG_MAP';

-- ------------------------------------------------------------
-- 22. LOAD AND VALIDATE APPLICATION CONFIGURATION
-- ------------------------------------------------------------

DO $$
DECLARE
    v_config_id BIGINT;
    v_secret_id BIGINT;
BEGIN
    SELECT resource_id INTO v_config_id
    FROM configuration_resources
    WHERE resource_name = 'orders-config'
      AND resource_type = 'CONFIG_MAP'
      AND namespace_id = (
          SELECT namespace_id
          FROM namespaces
          WHERE namespace_name = 'production'
      );

    SELECT resource_id INTO v_secret_id
    FROM configuration_resources
    WHERE resource_name = 'orders-secret'
      AND resource_type = 'SECRET'
      AND namespace_id = (
          SELECT namespace_id
          FROM namespaces
          WHERE namespace_name = 'production'
      );

    PERFORM load_application_configuration(
        'orders-api',
        'production',
        'production',
        v_config_id,
        v_secret_id
    );
END;
$$;

-- ------------------------------------------------------------
-- 23. TRANSACTIONAL SECRET ROTATION
-- ------------------------------------------------------------

DO $$
DECLARE
    v_admin BIGINT;
    v_secret_id BIGINT;
BEGIN
    SELECT identity_id
    INTO v_admin
    FROM identities
    WHERE identity_name = 'platform-admin';

    SELECT resource_id
    INTO v_secret_id
    FROM configuration_resources
    WHERE resource_name = 'orders-secret'
      AND namespace_id = (
          SELECT namespace_id
          FROM namespaces
          WHERE namespace_name = 'production'
      );

    PERFORM update_configuration_resource(
        v_secret_id,
        v_admin,
        '{
            "DATABASE_USER": "orders_service",
            "DATABASE_PASSWORD": "Rotated-Orders-Password-2026"
        }'::JSONB,
        'Scheduled credential rotation'
    );
END;
$$;

-- ------------------------------------------------------------
-- 24. RELOAD AFTER ROTATION
-- ------------------------------------------------------------

DO $$
DECLARE
    v_config_id BIGINT;
    v_secret_id BIGINT;
BEGIN
    SELECT resource_id INTO v_config_id
    FROM configuration_resources
    WHERE resource_name = 'orders-config'
      AND resource_type = 'CONFIG_MAP'
      AND namespace_id = (
          SELECT namespace_id
          FROM namespaces
          WHERE namespace_name = 'production'
      );

    SELECT resource_id INTO v_secret_id
    FROM configuration_resources
    WHERE resource_name = 'orders-secret'
      AND resource_type = 'SECRET'
      AND namespace_id = (
          SELECT namespace_id
          FROM namespaces
          WHERE namespace_name = 'production'
      );

    PERFORM load_application_configuration(
        'orders-api',
        'production',
        'production',
        v_config_id,
        v_secret_id
    );
END;
$$;

-- ------------------------------------------------------------
-- 25. VALID AND INVALID CONFIGURATION EXAMPLES
-- ------------------------------------------------------------

SELECT *
FROM validate_application_configuration(
    (
        SELECT resource_id
        FROM configuration_resources
        WHERE resource_name = 'orders-config'
          AND namespace_id = (
              SELECT namespace_id
              FROM namespaces
              WHERE namespace_name = 'production'
          )
    ),
    (
        SELECT resource_id
        FROM configuration_resources
        WHERE resource_name = 'orders-secret'
          AND namespace_id = (
              SELECT namespace_id
              FROM namespaces
              WHERE namespace_name = 'production'
          )
    )
);

-- ------------------------------------------------------------
-- 26. RETRIEVAL QUERIES
-- ------------------------------------------------------------

-- Resource metadata without exposing secret values.

SELECT *
FROM configuration_resource_report
ORDER BY namespace_name, resource_name;

-- Current configuration keys with automatic redaction.

SELECT *
FROM current_configuration_keys
ORDER BY resource_name, configuration_key;

-- Find all active resources in production.

SELECT
    r.resource_name,
    r.resource_type,
    r.current_version
FROM configuration_resources r
JOIN namespaces n
  ON n.namespace_id = r.namespace_id
WHERE n.namespace_name = 'production'
  AND r.status = 'ACTIVE';

-- ------------------------------------------------------------
-- 27. VERSION HISTORY
-- ------------------------------------------------------------

SELECT
    r.resource_name,
    v.version_number,
    v.change_reason,
    i.identity_name AS changed_by,
    v.created_at
FROM configuration_versions v
JOIN configuration_resources r
  ON r.resource_id = v.resource_id
JOIN identities i
  ON i.identity_id = v.created_by
ORDER BY r.resource_name, v.version_number;

-- ------------------------------------------------------------
-- 28. ENVIRONMENT CONFIGURATION REPORT
-- ------------------------------------------------------------

SELECT
    environment_name,
    target_variable,
    configuration_key,
    required
FROM environment_mappings
ORDER BY environment_name, target_variable;

-- ------------------------------------------------------------
-- 29. CONFIGURATION AGGREGATION
-- ------------------------------------------------------------

SELECT
    namespace_name,
    resource_type,
    COUNT(*) AS resource_count,
    SUM(configuration_key_count) AS total_keys,
    SUM(sensitive_key_count) AS sensitive_keys
FROM configuration_resource_report
WHERE status = 'ACTIVE'
GROUP BY namespace_name, resource_type
ORDER BY namespace_name, resource_type;

-- ------------------------------------------------------------
-- 30. APPLICATION SNAPSHOT REPORT
-- ------------------------------------------------------------

SELECT
    s.snapshot_id,
    s.application_name,
    n.namespace_name,
    s.environment_name,
    s.config_map_version,
    s.secret_version,
    s.validation_status,
    s.validation_message,
    s.loaded_at
FROM application_snapshots s
JOIN namespaces n
  ON n.namespace_id = s.namespace_id
ORDER BY s.created_at DESC;

-- ------------------------------------------------------------
-- 31. CTE: CURRENT SECRET ROTATION STATUS
-- ------------------------------------------------------------

WITH secret_versions AS (
    SELECT
        r.resource_id,
        r.resource_name,
        r.current_version,
        MAX(v.created_at) AS last_rotation
    FROM configuration_resources r
    JOIN configuration_versions v
      ON v.resource_id = r.resource_id
    WHERE r.resource_type = 'SECRET'
      AND r.status = 'ACTIVE'
    GROUP BY
        r.resource_id,
        r.resource_name,
        r.current_version
)
SELECT
    resource_name,
    current_version,
    last_rotation,
    CASE
        WHEN last_rotation < CURRENT_TIMESTAMP - INTERVAL '90 days'
        THEN 'ROTATION_REVIEW_REQUIRED'
        ELSE 'CURRENT'
    END AS rotation_status
FROM secret_versions;

-- ------------------------------------------------------------
-- 32. ACCESS-CONTROL VALIDATION
-- ------------------------------------------------------------

SELECT
    i.identity_name,
    n.namespace_name,
    p.resource_type,
    p.permission
FROM identity_permissions p
JOIN identities i
  ON i.identity_id = p.identity_id
JOIN namespaces n
  ON n.namespace_id = p.namespace_id
ORDER BY i.identity_name, n.namespace_name;

-- ------------------------------------------------------------
-- 33. IMMUTABILITY FAILURE TEST
-- ------------------------------------------------------------

DO $$
DECLARE
    v_immutable_id BIGINT;
    v_version_id BIGINT;
BEGIN
    SELECT resource_id
    INTO v_immutable_id
    FROM configuration_resources
    WHERE resource_name = 'immutable-runtime-config';

    SELECT version_id
    INTO v_version_id
    FROM configuration_versions
    WHERE resource_id = v_immutable_id
      AND version_number = 1;

    BEGIN
        UPDATE configuration_entries
        SET configuration_value = 'CHANGED'
        WHERE version_id = v_version_id
          AND configuration_key = 'APP_PORT';

    EXCEPTION WHEN OTHERS THEN
        RAISE NOTICE 'Expected immutability failure: %', SQLERRM;
    END;
END;
$$;

-- ------------------------------------------------------------
-- 34. RESOURCE DELETION EXAMPLE
-- ------------------------------------------------------------

-- Soft deletion retains historical version records.

UPDATE configuration_resources
SET status = 'DELETED'
WHERE resource_name = 'immutable-runtime-config';

-- ------------------------------------------------------------
-- 35. AUDIT REPORT
-- ------------------------------------------------------------

SELECT
    a.audit_id,
    i.identity_name,
    r.resource_name,
    a.operation,
    a.result,
    a.details,
    a.created_at
FROM configuration_audit a
LEFT JOIN identities i
  ON i.identity_id = a.identity_id
LEFT JOIN configuration_resources r
  ON r.resource_id = a.resource_id
ORDER BY a.created_at DESC;

COMMIT;

-- ============================================================
-- END OF CONFIGURATION MANAGEMENT DATABASE
--
-- Production hardening requirements:
-- 1. Encrypt secret values using an external KMS.
-- 2. Do not grant application identities direct table access.
-- 3. Expose controlled procedures through restricted roles.
-- 4. Use TLS for database connections.
-- 5. Audit privileged access.
-- 6. Use short-lived credentials where possible.
-- 7. Never include secret values in logs or diagnostic views.
-- 8. Apply retention and backup encryption policies.
-- 9. Coordinate database credential rotation with consumers.
-- 10. Use transactional deployment and rollback procedures.
-- ============================================================
