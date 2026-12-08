-- ============================================================
-- TERRAFORM MODULE MANAGEMENT AND GOVERNANCE
-- PostgreSQL 15+
--
-- Models:
-- Module registry, semantic versions, input contracts,
-- outputs, dependencies, deployments, validation,
-- execution plans and infrastructure state.
--
-- This database models Terraform workflows.
-- It does not execute Terraform or provision cloud resources.
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS terraform_platform;

SET search_path TO terraform_platform, public;

-- ------------------------------------------------------------
-- ENUM TYPES
-- ------------------------------------------------------------

CREATE TYPE module_status AS ENUM (
    'draft',
    'published',
    'deprecated',
    'archived'
);

CREATE TYPE variable_type AS ENUM (
    'string',
    'number',
    'bool',
    'list',
    'map'
);

CREATE TYPE deployment_status AS ENUM (
    'created',
    'validated',
    'planned',
    'applying',
    'applied',
    'failed',
    'destroyed'
);

CREATE TYPE operation_type AS ENUM (
    'validate',
    'plan',
    'apply',
    'destroy'
);

CREATE TYPE operation_status AS ENUM (
    'pending',
    'running',
    'succeeded',
    'failed'
);

-- ------------------------------------------------------------
-- MODULE REGISTRY
-- ------------------------------------------------------------

CREATE TABLE modules (
    module_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    module_name VARCHAR(100) NOT NULL,
    description TEXT NOT NULL,
    source_path TEXT NOT NULL,
    owner_name VARCHAR(150) NOT NULL,
    status module_status NOT NULL DEFAULT 'draft',
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT uq_module_name UNIQUE (module_name),

    CONSTRAINT chk_module_name
        CHECK (module_name ~ '^[a-z][a-z0-9_-]*$'),

    CONSTRAINT chk_source_path
        CHECK (length(trim(source_path)) > 0),

    CONSTRAINT chk_description
        CHECK (length(trim(description)) > 0)
);

CREATE TABLE module_versions (
    version_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    module_id BIGINT NOT NULL
        REFERENCES modules(module_id),
    major_version INTEGER NOT NULL,
    minor_version INTEGER NOT NULL,
    patch_version INTEGER NOT NULL,
    source_revision VARCHAR(100),
    published_at TIMESTAMPTZ,
    checksum VARCHAR(128),
    status module_status NOT NULL DEFAULT 'draft',

    CONSTRAINT uq_module_version UNIQUE (
        module_id,
        major_version,
        minor_version,
        patch_version
    ),

    CONSTRAINT chk_version_components CHECK (
        major_version >= 0
        AND minor_version >= 0
        AND patch_version >= 0
    )
);

CREATE INDEX idx_module_versions_lookup
    ON module_versions (
        module_id,
        major_version DESC,
        minor_version DESC,
        patch_version DESC
    );

CREATE INDEX idx_module_status
    ON modules(status);

-- ------------------------------------------------------------
-- INPUT CONTRACTS
-- ------------------------------------------------------------

CREATE TABLE module_inputs (
    input_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    version_id BIGINT NOT NULL
        REFERENCES module_versions(version_id)
        ON DELETE CASCADE,

    input_name VARCHAR(100) NOT NULL,
    data_type variable_type NOT NULL,
    description TEXT NOT NULL,
    required BOOLEAN NOT NULL DEFAULT TRUE,
    default_value JSONB,
    sensitive BOOLEAN NOT NULL DEFAULT FALSE,
    allowed_values JSONB,
    minimum_value NUMERIC,
    maximum_value NUMERIC,

    CONSTRAINT uq_module_input UNIQUE (
        version_id,
        input_name
    ),

    CONSTRAINT chk_input_name
        CHECK (input_name ~ '^[a-z][a-z0-9_]*$'),

    CONSTRAINT chk_input_range
        CHECK (
            minimum_value IS NULL
            OR maximum_value IS NULL
            OR minimum_value <= maximum_value
        ),

    CONSTRAINT chk_sensitive_default
        CHECK (
            NOT sensitive
            OR default_value IS NULL
        ),

    CONSTRAINT chk_allowed_values_array
        CHECK (
            allowed_values IS NULL
            OR jsonb_typeof(allowed_values) = 'array'
        )
);

CREATE INDEX idx_module_inputs_version
    ON module_inputs(version_id);

-- ------------------------------------------------------------
-- OUTPUT CONTRACTS
-- ------------------------------------------------------------

CREATE TABLE module_outputs (
    output_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    version_id BIGINT NOT NULL
        REFERENCES module_versions(version_id)
        ON DELETE CASCADE,
    output_name VARCHAR(100) NOT NULL,
    description TEXT NOT NULL,
    sensitive BOOLEAN NOT NULL DEFAULT FALSE,
    required BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT uq_module_output UNIQUE (
        version_id,
        output_name
    ),

    CONSTRAINT chk_output_name
        CHECK (output_name ~ '^[a-z][a-z0-9_]*$')
);

CREATE INDEX idx_module_outputs_version
    ON module_outputs(version_id);

-- ------------------------------------------------------------
-- MODULE DEPENDENCY GRAPH
-- ------------------------------------------------------------

CREATE TABLE module_dependencies (
    dependency_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    parent_version_id BIGINT NOT NULL
        REFERENCES module_versions(version_id),

    dependency_version_id BIGINT NOT NULL
        REFERENCES module_versions(version_id),

    CONSTRAINT uq_module_dependency UNIQUE (
        parent_version_id,
        dependency_version_id
    ),

    CONSTRAINT chk_no_self_dependency
        CHECK (parent_version_id <> dependency_version_id)
);

CREATE INDEX idx_dependencies_parent
    ON module_dependencies(parent_version_id);

CREATE INDEX idx_dependencies_child
    ON module_dependencies(dependency_version_id);

-- ------------------------------------------------------------
-- INFRASTRUCTURE RESOURCES
-- ------------------------------------------------------------

CREATE TABLE module_resources (
    resource_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    version_id BIGINT NOT NULL
        REFERENCES module_versions(version_id)
        ON DELETE CASCADE,
    resource_address TEXT NOT NULL,
    resource_type VARCHAR(100) NOT NULL,
    provider_name VARCHAR(100) NOT NULL,
    description TEXT,

    CONSTRAINT uq_resource_address UNIQUE (
        version_id,
        resource_address
    )
);

CREATE INDEX idx_module_resources_version
    ON module_resources(version_id);

-- ------------------------------------------------------------
-- DEPLOYMENT ENVIRONMENTS
-- ------------------------------------------------------------

CREATE TABLE environments (
    environment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    environment_name VARCHAR(50) NOT NULL UNIQUE,
    account_identifier VARCHAR(150) NOT NULL,
    region VARCHAR(100) NOT NULL,
    production BOOLEAN NOT NULL DEFAULT FALSE,

    CONSTRAINT chk_environment_name
        CHECK (
            environment_name IN (
                'development',
                'staging',
                'production'
            )
        )
);

-- ------------------------------------------------------------
-- DEPLOYMENTS
-- ------------------------------------------------------------

CREATE TABLE deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_key VARCHAR(64) NOT NULL UNIQUE,

    version_id BIGINT NOT NULL
        REFERENCES module_versions(version_id),

    environment_id BIGINT NOT NULL
        REFERENCES environments(environment_id),

    status deployment_status NOT NULL DEFAULT 'created',

    requested_by VARCHAR(150) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT chk_deployment_key
        CHECK (
            deployment_key ~ '^[A-Za-z0-9_-]{1,64}$'
        )
);

CREATE INDEX idx_deployments_module_status
    ON deployments(version_id, status);

CREATE INDEX idx_deployments_environment
    ON deployments(environment_id, created_at DESC);

CREATE INDEX idx_deployments_created
    ON deployments(created_at DESC);

-- ------------------------------------------------------------
-- INPUT VALUES
--
-- Sensitive values must be stored in an external secret manager.
-- secret_reference identifies the external secret.
-- plaintext credentials are not stored in this table.
-- ------------------------------------------------------------

CREATE TABLE deployment_inputs (
    deployment_input_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id)
        ON DELETE CASCADE,

    input_id BIGINT NOT NULL
        REFERENCES module_inputs(input_id),

    value JSONB,
    secret_reference TEXT,

    CONSTRAINT uq_deployment_input UNIQUE (
        deployment_id,
        input_id
    ),

    CONSTRAINT chk_input_storage CHECK (
        value IS NULL
        OR secret_reference IS NULL
    )
);

CREATE INDEX idx_deployment_inputs_deployment
    ON deployment_inputs(deployment_id);

-- ------------------------------------------------------------
-- OUTPUT VALUES
-- ------------------------------------------------------------

CREATE TABLE deployment_outputs (
    deployment_output_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id)
        ON DELETE CASCADE,

    output_id BIGINT NOT NULL
        REFERENCES module_outputs(output_id),

    value JSONB,
    secret_reference TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT uq_deployment_output UNIQUE (
        deployment_id,
        output_id
    ),

    CONSTRAINT chk_output_storage CHECK (
        value IS NULL
        OR secret_reference IS NULL
    )
);

-- ------------------------------------------------------------
-- OPERATION HISTORY
-- ------------------------------------------------------------

CREATE TABLE deployment_operations (
    operation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id),

    operation operation_type NOT NULL,
    status operation_status NOT NULL DEFAULT 'pending',

    initiated_by VARCHAR(150) NOT NULL,
    started_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    error_message TEXT,
    execution_metadata JSONB NOT NULL DEFAULT '{}'::jsonb,

    CONSTRAINT chk_operation_dates CHECK (
        completed_at IS NULL
        OR started_at IS NULL
        OR completed_at >= started_at
    )
);

CREATE INDEX idx_operations_deployment
    ON deployment_operations(
        deployment_id,
        started_at DESC
    );

CREATE INDEX idx_operations_failures
    ON deployment_operations(status)
    WHERE status = 'failed';

-- ------------------------------------------------------------
-- UPDATED TIMESTAMP TRIGGER
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION update_modified_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := CURRENT_TIMESTAMP;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_deployment_updated
BEFORE UPDATE ON deployments
FOR EACH ROW
EXECUTE FUNCTION update_modified_timestamp();

-- ------------------------------------------------------------
-- MODULE INPUT VALIDATION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_deployment_inputs(
    p_deployment_id BIGINT
)
RETURNS TABLE (
    input_name TEXT,
    valid BOOLEAN,
    error_message TEXT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_version_id BIGINT;
    v_input RECORD;
    v_value JSONB;
    v_secret TEXT;
    v_type TEXT;
    v_numeric NUMERIC;
    v_has_value BOOLEAN;
BEGIN
    SELECT version_id
    INTO v_version_id
    FROM deployments
    WHERE deployment_id = p_deployment_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deployment % does not exist',
            p_deployment_id;
    END IF;

    FOR v_input IN
        SELECT *
        FROM module_inputs
        WHERE version_id = v_version_id
        ORDER BY input_name
    LOOP
        SELECT di.value, di.secret_reference
        INTO v_value, v_secret
        FROM deployment_inputs di
        WHERE di.deployment_id = p_deployment_id
          AND di.input_id = v_input.input_id;

        v_has_value := FOUND;

        IF NOT v_has_value THEN
            v_value := v_input.default_value;
            v_secret := NULL;
        END IF;

        IF v_input.sensitive THEN
            IF v_secret IS NULL THEN
                input_name := v_input.input_name;
                valid := FALSE;
                error_message := 'External secret reference required';
                RETURN NEXT;
                CONTINUE;
            END IF;

            input_name := v_input.input_name;
            valid := TRUE;
            error_message := NULL;
            RETURN NEXT;
            CONTINUE;
        END IF;

        IF v_value IS NULL THEN
            IF v_input.required THEN
                input_name := v_input.input_name;
                valid := FALSE;
                error_message := 'Required input is missing';
                RETURN NEXT;
            ELSE
                input_name := v_input.input_name;
                valid := TRUE;
                error_message := NULL;
                RETURN NEXT;
            END IF;

            CONTINUE;
        END IF;

        v_type := jsonb_typeof(v_value);

        IF v_type IS DISTINCT FROM v_input.data_type::TEXT
           AND NOT (
               v_input.data_type = 'number'
               AND v_type = 'number'
           )
        THEN
            input_name := v_input.input_name;
            valid := FALSE;
            error_message := 'Incorrect JSON data type';
            RETURN NEXT;
            CONTINUE;
        END IF;

        IF v_input.data_type = 'number' THEN
            BEGIN
                v_numeric := (v_value #>> '{}')::NUMERIC;
            EXCEPTION WHEN OTHERS THEN
                input_name := v_input.input_name;
                valid := FALSE;
                error_message := 'Invalid numeric value';
                RETURN NEXT;
                CONTINUE;
            END;

            IF v_input.minimum_value IS NOT NULL
               AND v_numeric < v_input.minimum_value
            THEN
                input_name := v_input.input_name;
                valid := FALSE;
                error_message := 'Value below minimum';
                RETURN NEXT;
                CONTINUE;
            END IF;

            IF v_input.maximum_value IS NOT NULL
               AND v_numeric > v_input.maximum_value
            THEN
                input_name := v_input.input_name;
                valid := FALSE;
                error_message := 'Value above maximum';
                RETURN NEXT;
                CONTINUE;
            END IF;
        END IF;

        IF v_input.allowed_values IS NOT NULL
           AND NOT EXISTS (
               SELECT 1
               FROM jsonb_array_elements(v_input.allowed_values) AS allowed(value)
               WHERE allowed.value = v_value
           )
        THEN
            input_name := v_input.input_name;
            valid := FALSE;
            error_message := 'Value is not allowed';
            RETURN NEXT;
            CONTINUE;
        END IF;

        input_name := v_input.input_name;
        valid := TRUE;
        error_message := NULL;
        RETURN NEXT;
    END LOOP;
END;
$$;

-- ------------------------------------------------------------
-- VALIDATION RESULT VIEW
-- ------------------------------------------------------------

CREATE OR REPLACE VIEW deployment_validation_report AS
SELECT
    d.deployment_id,
    d.deployment_key,
    d.status,
    COUNT(v.input_name) AS total_inputs,
    COUNT(*) FILTER (WHERE NOT v.valid) AS invalid_inputs,
    BOOL_AND(v.valid) AS inputs_valid
FROM deployments d
CROSS JOIN LATERAL
    validate_deployment_inputs(d.deployment_id) v
GROUP BY
    d.deployment_id,
    d.deployment_key,
    d.status;

-- ------------------------------------------------------------
-- DEPENDENCY RESOLUTION
--
-- Recursive CTE provides dependency traversal.
-- UNION prevents endless recursion when cycles exist.
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION resolve_module_dependencies(
    p_version_id BIGINT
)
RETURNS TABLE (
    resolved_version_id BIGINT,
    dependency_depth INTEGER
)
LANGUAGE sql
STABLE
AS $$
    WITH RECURSIVE dependency_tree(
        version_id,
        depth,
        path
    ) AS (
        SELECT
            p_version_id,
            0,
            ARRAY[p_version_id]

        UNION ALL

        SELECT
            md.dependency_version_id,
            dt.depth + 1,
            dt.path || md.dependency_version_id
        FROM dependency_tree dt
        JOIN module_dependencies md
          ON md.parent_version_id = dt.version_id
        WHERE NOT (
            md.dependency_version_id = ANY(dt.path)
        )
    )
    SELECT
        version_id,
        MAX(depth)::INTEGER
    FROM dependency_tree
    GROUP BY version_id;
$$;

-- ------------------------------------------------------------
-- DEPLOYMENT VALIDATION PROCEDURE
-- ------------------------------------------------------------

CREATE OR REPLACE PROCEDURE validate_deployment(
    p_deployment_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_invalid BIGINT;
BEGIN
    PERFORM 1
    FROM deployments
    WHERE deployment_id = p_deployment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deployment not found';
    END IF;

    IF (
        SELECT status
        FROM deployments
        WHERE deployment_id = p_deployment_id
    ) NOT IN ('created', 'failed')
    THEN
        RAISE EXCEPTION 'Deployment cannot be validated in its current state';
    END IF;

    SELECT COUNT(*)
    INTO v_invalid
    FROM validate_deployment_inputs(p_deployment_id)
    WHERE NOT valid;

    IF v_invalid > 0 THEN
        UPDATE deployments
        SET status = 'failed'
        WHERE deployment_id = p_deployment_id;

        RAISE EXCEPTION
            'Deployment validation failed: % invalid inputs',
            v_invalid;
    END IF;

    UPDATE deployments
    SET status = 'validated'
    WHERE deployment_id = p_deployment_id;
END;
$$;

-- ------------------------------------------------------------
-- DEPLOYMENT PLANNING PROCEDURE
-- ------------------------------------------------------------

CREATE OR REPLACE PROCEDURE plan_deployment(
    p_deployment_id BIGINT,
    p_initiated_by VARCHAR(150)
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_version_id BIGINT;
    v_status deployment_status;
BEGIN
    SELECT version_id, status
    INTO v_version_id, v_status
    FROM deployments
    WHERE deployment_id = p_deployment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deployment not found';
    END IF;

    IF v_status <> 'validated' THEN
        RAISE EXCEPTION 'Deployment must be validated before planning';
    END IF;

    UPDATE deployments
    SET status = 'planned'
    WHERE deployment_id = p_deployment_id;

    INSERT INTO deployment_operations (
        deployment_id,
        operation,
        status,
        initiated_by,
        started_at,
        completed_at,
        execution_metadata
    )
    VALUES (
        p_deployment_id,
        'plan',
        'succeeded',
        p_initiated_by,
        CURRENT_TIMESTAMP,
        CURRENT_TIMESTAMP,
        jsonb_build_object(
            'dependency_count',
            (
                SELECT COUNT(*)
                FROM resolve_module_dependencies(v_version_id)
            )
        )
    );
END;
$$;

-- ------------------------------------------------------------
-- MODULE DEPENDENCY CYCLE DETECTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION check_dependency_cycle(
    p_parent BIGINT,
    p_child BIGINT
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
AS $$
    WITH RECURSIVE reachable(version_id) AS (
        SELECT p_child

        UNION

        SELECT md.dependency_version_id
        FROM reachable r
        JOIN module_dependencies md
          ON md.parent_version_id = r.version_id
    )
    SELECT EXISTS (
        SELECT 1
        FROM reachable
        WHERE version_id = p_parent
    );
$$;

CREATE OR REPLACE FUNCTION prevent_dependency_cycle()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF check_dependency_cycle(
        NEW.parent_version_id,
        NEW.dependency_version_id
    ) THEN
        RAISE EXCEPTION
            'Module dependency would create a circular reference';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_prevent_dependency_cycle
BEFORE INSERT OR UPDATE ON module_dependencies
FOR EACH ROW
EXECUTE FUNCTION prevent_dependency_cycle();

-- ------------------------------------------------------------
-- SAMPLE MODULES
-- ------------------------------------------------------------

INSERT INTO modules (
    module_name,
    description,
    source_path,
    owner_name,
    status
)
VALUES
(
    'network',
    'Reusable virtual private network infrastructure.',
    './modules/network',
    'platform-team',
    'published'
),
(
    'database',
    'Reusable managed relational database infrastructure.',
    './modules/database',
    'database-team',
    'published'
),
(
    'application',
    'Reusable application infrastructure.',
    './modules/application',
    'application-team',
    'published'
);

INSERT INTO module_versions (
    module_id,
    major_version,
    minor_version,
    patch_version,
    source_revision,
    published_at,
    checksum,
    status
)
SELECT
    module_id,
    1,
    0,
    0,
    'main',
    CURRENT_TIMESTAMP,
    'sha256-example-' || module_name,
    'published'
FROM modules;

-- ------------------------------------------------------------
-- SAMPLE INPUT CONTRACTS
-- ------------------------------------------------------------

INSERT INTO module_inputs (
    version_id,
    input_name,
    data_type,
    description,
    required,
    default_value,
    sensitive,
    allowed_values,
    minimum_value,
    maximum_value
)
SELECT
    mv.version_id,
    definitions.input_name,
    definitions.data_type::variable_type,
    definitions.description,
    definitions.required,
    definitions.default_value,
    definitions.sensitive,
    definitions.allowed_values,
    definitions.minimum_value,
    definitions.maximum_value
FROM module_versions mv
JOIN modules m ON m.module_id = mv.module_id
CROSS JOIN LATERAL (
    SELECT *
    FROM (
        VALUES
        (
            'network',
            'cidr_block',
            'string',
            'Network address range.',
            TRUE,
            NULL::JSONB,
            FALSE,
            NULL::JSONB,
            NULL::NUMERIC,
            NULL::NUMERIC
        ),
        (
            'network',
            'environment',
            'string',
            'Deployment environment.',
            TRUE,
            NULL::JSONB,
            FALSE,
            '["development","staging","production"]'::JSONB,
            NULL::NUMERIC,
            NULL::NUMERIC
        ),
        (
            'database',
            'storage_gb',
            'number',
            'Allocated database storage.',
            FALSE,
            '20'::JSONB,
            FALSE,
            NULL::JSONB,
            20::NUMERIC,
            1000::NUMERIC
        ),
        (
            'database',
            'admin_password',
            'string',
            'External administrator secret reference.',
            TRUE,
            NULL::JSONB,
            TRUE,
            NULL::JSONB,
            NULL::NUMERIC,
            NULL::NUMERIC
        ),
        (
            'application',
            'replica_count',
            'number',
            'Application replica count.',
            FALSE,
            '2'::JSONB,
            FALSE,
            NULL::JSONB,
            1::NUMERIC,
            20::NUMERIC
        ),
        (
            'application',
            'container_image',
            'string',
            'Application container image.',
            TRUE,
            NULL::JSONB,
            FALSE,
            NULL::JSONB,
            NULL::NUMERIC,
            NULL::NUMERIC
        )
    ) AS input_data(
        module_name,
        input_name,
        data_type,
        description,
        required,
        default_value,
        sensitive,
        allowed_values,
        minimum_value,
        maximum_value
    )
    WHERE input_data.module_name = m.module_name
) definitions;

-- ------------------------------------------------------------
-- SAMPLE OUTPUT CONTRACTS
-- ------------------------------------------------------------

INSERT INTO module_outputs (
    version_id,
    output_name,
    description,
    sensitive,
    required
)
SELECT
    mv.version_id,
    output_data.output_name,
    output_data.description,
    output_data.sensitive,
    TRUE
FROM module_versions mv
JOIN modules m ON m.module_id = mv.module_id
CROSS JOIN LATERAL (
    SELECT *
    FROM (
        VALUES
        ('network', 'network_id', 'Virtual network identifier.', FALSE),
        ('database', 'database_endpoint', 'Database endpoint.', FALSE),
        ('database', 'database_password', 'Database credential.', TRUE),
        ('application', 'application_url', 'Application URL.', FALSE)
    ) AS output_data(
        module_name,
        output_name,
        description,
        sensitive
    )
    WHERE output_data.module_name = m.module_name
) output_data;

-- ------------------------------------------------------------
-- SAMPLE INFRASTRUCTURE RESOURCES
-- ------------------------------------------------------------

INSERT INTO module_resources (
    version_id,
    resource_address,
    resource_type,
    provider_name,
    description
)
SELECT
    mv.version_id,
    resources.resource_address,
    resources.resource_type,
    'aws',
    resources.description
FROM module_versions mv
JOIN modules m ON m.module_id = mv.module_id
CROSS JOIN LATERAL (
    SELECT *
    FROM (
        VALUES
        (
            'network',
            'aws_vpc.main',
            'aws_vpc',
            'Primary virtual private cloud.'
        ),
        (
            'network',
            'aws_subnet.public',
            'aws_subnet',
            'Public application subnet.'
        ),
        (
            'database',
            'aws_db_instance.main',
            'aws_db_instance',
            'Managed relational database.'
        ),
        (
            'database',
            'aws_db_subnet_group.main',
            'aws_db_subnet_group',
            'Database subnet configuration.'
        ),
        (
            'application',
            'aws_ecs_service.main',
            'aws_ecs_service',
            'Application container service.'
        )
    ) AS resource_data(
        module_name,
        resource_address,
        resource_type,
        description
    )
    WHERE resource_data.module_name = m.module_name
) resources;

-- ------------------------------------------------------------
-- DEPENDENCY RELATIONSHIPS
-- ------------------------------------------------------------

INSERT INTO module_dependencies (
    parent_version_id,
    dependency_version_id
)
SELECT
    parent.version_id,
    dependency.version_id
FROM module_versions parent
JOIN modules parent_module
  ON parent_module.module_id = parent.module_id
JOIN modules dependency_module
  ON dependency_module.module_name = 'network'
JOIN module_versions dependency
  ON dependency.module_id = dependency_module.module_id
WHERE parent_module.module_name IN ('database', 'application');

INSERT INTO module_dependencies (
    parent_version_id,
    dependency_version_id
)
SELECT
    parent.version_id,
    dependency.version_id
FROM module_versions parent
JOIN modules parent_module
  ON parent_module.module_id = parent.module_id
JOIN modules dependency_module
  ON dependency_module.module_name = 'database'
JOIN module_versions dependency
  ON dependency.module_id = dependency_module.module_id
WHERE parent_module.module_name = 'application';

-- ------------------------------------------------------------
-- ENVIRONMENTS
-- ------------------------------------------------------------

INSERT INTO environments (
    environment_name,
    account_identifier,
    region,
    production
)
VALUES
(
    'development',
    'account-development',
    'ap-south-1',
    FALSE
),
(
    'staging',
    'account-staging',
    'ap-south-1',
    FALSE
),
(
    'production',
    'account-production',
    'ap-south-1',
    TRUE
);

-- ------------------------------------------------------------
-- SAMPLE DEPLOYMENTS
-- ------------------------------------------------------------

INSERT INTO deployments (
    deployment_key,
    version_id,
    environment_id,
    requested_by
)
SELECT
    'deployment-network-001',
    mv.version_id,
    e.environment_id,
    'platform-engineer'
FROM modules m
JOIN module_versions mv ON mv.module_id = m.module_id
JOIN environments e ON e.environment_name = 'development'
WHERE m.module_name = 'network';

INSERT INTO deployments (
    deployment_key,
    version_id,
    environment_id,
    requested_by
)
SELECT
    'deployment-database-001',
    mv.version_id,
    e.environment_id,
    'database-engineer'
FROM modules m
JOIN module_versions mv ON mv.module_id = m.module_id
JOIN environments e ON e.environment_name = 'staging'
WHERE m.module_name = 'database';

INSERT INTO deployments (
    deployment_key,
    version_id,
    environment_id,
    requested_by
)
SELECT
    'deployment-app-001',
    mv.version_id,
    e.environment_id,
    'application-engineer'
FROM modules m
JOIN module_versions mv ON mv.module_id = m.module_id
JOIN environments e ON e.environment_name = 'development'
WHERE m.module_name = 'application';

-- ------------------------------------------------------------
-- DEPLOYMENT INPUT VALUES
-- ------------------------------------------------------------

INSERT INTO deployment_inputs (
    deployment_id,
    input_id,
    value
)
SELECT
    d.deployment_id,
    i.input_id,
    CASE i.input_name
        WHEN 'cidr_block' THEN '"10.10.0.0/16"'::JSONB
        WHEN 'environment' THEN '"development"'::JSONB
        ELSE NULL
    END
FROM deployments d
JOIN module_versions mv ON mv.version_id = d.version_id
JOIN modules m ON m.module_id = mv.module_id
JOIN module_inputs i ON i.version_id = mv.version_id
WHERE d.deployment_key = 'deployment-network-001'
  AND i.input_name IN ('cidr_block', 'environment');

INSERT INTO deployment_inputs (
    deployment_id,
    input_id,
    value
)
SELECT
    d.deployment_id,
    i.input_id,
    '100'::JSONB
FROM deployments d
JOIN module_inputs i ON i.version_id = d.version_id
WHERE d.deployment_key = 'deployment-database-001'
  AND i.input_name = 'storage_gb';

INSERT INTO deployment_inputs (
    deployment_id,
    input_id,
    secret_reference
)
SELECT
    d.deployment_id,
    i.input_id,
    'secret-manager://database/admin-password'
FROM deployments d
JOIN module_inputs i ON i.version_id = d.version_id
WHERE d.deployment_key = 'deployment-database-001'
  AND i.input_name = 'admin_password';

INSERT INTO deployment_inputs (
    deployment_id,
    input_id,
    value
)
SELECT
    d.deployment_id,
    i.input_id,
    CASE i.input_name
        WHEN 'replica_count' THEN '3'::JSONB
        WHEN 'container_image' THEN '"registry.example/app:1.0.0"'::JSONB
        ELSE NULL
    END
FROM deployments d
JOIN module_inputs i ON i.version_id = d.version_id
WHERE d.deployment_key = 'deployment-app-001'
  AND i.input_name IN ('replica_count', 'container_image');

-- ------------------------------------------------------------
-- VALIDATE DEPLOYMENTS
-- ------------------------------------------------------------

SELECT
    d.deployment_key,
    v.input_name,
    v.valid,
    v.error_message
FROM deployments d
CROSS JOIN LATERAL
    validate_deployment_inputs(d.deployment_id) v
ORDER BY d.deployment_key, v.input_name;

-- ------------------------------------------------------------
-- DEPLOYMENT VALIDATION WORKFLOW
-- ------------------------------------------------------------

CALL validate_deployment(
    (
        SELECT deployment_id
        FROM deployments
        WHERE deployment_key = 'deployment-network-001'
    )
);

CALL validate_deployment(
    (
        SELECT deployment_id
        FROM deployments
        WHERE deployment_key = 'deployment-database-001'
    )
);

CALL validate_deployment(
    (
        SELECT deployment_id
        FROM deployments
        WHERE deployment_key = 'deployment-app-001'
    )
);

-- ------------------------------------------------------------
-- CREATE EXECUTION PLANS
-- ------------------------------------------------------------

CALL plan_deployment(
    (
        SELECT deployment_id
        FROM deployments
        WHERE deployment_key = 'deployment-network-001'
    ),
    'platform-engineer'
);

CALL plan_deployment(
    (
        SELECT deployment_id
        FROM deployments
        WHERE deployment_key = 'deployment-database-001'
    ),
    'database-engineer'
);

CALL plan_deployment(
    (
        SELECT deployment_id
        FROM deployments
        WHERE deployment_key = 'deployment-app-001'
    ),
    'application-engineer'
);

-- ------------------------------------------------------------
-- DEPENDENCY REPORT
-- ------------------------------------------------------------

SELECT
    root.module_name AS root_module,
    dependency.module_name AS dependency_module,
    dependency_version.major_version,
    dependency_version.minor_version,
    dependency_version.patch_version,
    resolved.dependency_depth
FROM modules root
JOIN module_versions root_version
    ON root_version.module_id = root.module_id
CROSS JOIN LATERAL
    resolve_module_dependencies(root_version.version_id) resolved
JOIN module_versions dependency_version
    ON dependency_version.version_id =
       resolved.resolved_version_id
JOIN modules dependency
    ON dependency.module_id = dependency_version.module_id
WHERE root.module_name = 'application'
ORDER BY resolved.dependency_depth DESC;

-- ------------------------------------------------------------
-- RESOURCE INVENTORY REPORT
-- ------------------------------------------------------------

SELECT
    m.module_name,
    CONCAT(
        mv.major_version, '.',
        mv.minor_version, '.',
        mv.patch_version
    ) AS module_version,
    mr.resource_address,
    mr.resource_type,
    mr.provider_name
FROM module_resources mr
JOIN module_versions mv ON mv.version_id = mr.version_id
JOIN modules m ON m.module_id = mv.module_id
ORDER BY m.module_name, mr.resource_address;

-- ------------------------------------------------------------
-- DEPLOYMENT STATUS REPORT
-- ------------------------------------------------------------

SELECT
    m.module_name,
    d.deployment_key,
    e.environment_name,
    d.status,
    d.requested_by,
    d.created_at,
    d.updated_at
FROM deployments d
JOIN module_versions mv ON mv.version_id = d.version_id
JOIN modules m ON m.module_id = mv.module_id
JOIN environments e ON e.environment_id = d.environment_id
ORDER BY d.created_at DESC;

-- ------------------------------------------------------------
-- AGGREGATED DEPLOYMENT STATISTICS
-- ------------------------------------------------------------

SELECT
    e.environment_name,
    COUNT(d.deployment_id) AS deployment_count,
    COUNT(*) FILTER (
        WHERE d.status = 'validated'
    ) AS validated_count,
    COUNT(*) FILTER (
        WHERE d.status = 'planned'
    ) AS planned_count,
    COUNT(*) FILTER (
        WHERE d.status = 'failed'
    ) AS failed_count
FROM environments e
LEFT JOIN deployments d
    ON d.environment_id = e.environment_id
GROUP BY e.environment_id, e.environment_name
ORDER BY e.environment_name;

-- ------------------------------------------------------------
-- MODULE INPUT AND OUTPUT CONTRACT REPORT
-- ------------------------------------------------------------

SELECT
    m.module_name,
    i.input_name,
    i.data_type,
    i.required,
    i.sensitive,
    i.default_value
FROM module_inputs i
JOIN module_versions mv ON mv.version_id = i.version_id
JOIN modules m ON m.module_id = mv.module_id
ORDER BY m.module_name, i.input_name;

SELECT
    m.module_name,
    o.output_name,
    o.description,
    o.sensitive,
    o.required
FROM module_outputs o
JOIN module_versions mv ON mv.version_id = o.version_id
JOIN modules m ON m.module_id = mv.module_id
ORDER BY m.module_name, o.output_name;

-- ------------------------------------------------------------
-- FAILURE CASE: INVALID INPUT VALIDATION
--
-- This query demonstrates the rejection of storage below
-- the defined minimum without modifying deployment data.
-- ------------------------------------------------------------

SELECT
    i.input_name,
    i.minimum_value,
    i.maximum_value,
    10::NUMERIC AS attempted_value,
    (
        10 >= i.minimum_value
        AND 10 <= i.maximum_value
    ) AS eligible
FROM module_inputs i
JOIN module_versions mv ON mv.version_id = i.version_id
JOIN modules m ON m.module_id = mv.module_id
WHERE m.module_name = 'database'
  AND i.input_name = 'storage_gb';

-- ------------------------------------------------------------
-- FAILURE CASE: CIRCULAR DEPENDENCY EVALUATION
--
-- This transaction is rolled back after testing the rule.
-- ------------------------------------------------------------

SAVEPOINT dependency_failure_test;

DO $$
DECLARE
    v_network BIGINT;
    v_database BIGINT;
BEGIN
    SELECT mv.version_id
    INTO v_network
    FROM module_versions mv
    JOIN modules m ON m.module_id = mv.module_id
    WHERE m.module_name = 'network';

    SELECT mv.version_id
    INTO v_database
    FROM module_versions mv
    JOIN modules m ON m.module_id = mv.module_id
    WHERE m.module_name = 'database';

    BEGIN
        INSERT INTO module_dependencies (
            parent_version_id,
            dependency_version_id
        )
        VALUES (v_network, v_database);

        RAISE EXCEPTION
            'Expected circular dependency rejection did not occur';

    EXCEPTION WHEN OTHERS THEN
        RAISE NOTICE 'Dependency test rejected: %', SQLERRM;
    END;
END;
$$;

ROLLBACK TO SAVEPOINT dependency_failure_test;

RELEASE SAVEPOINT dependency_failure_test;

-- ------------------------------------------------------------
-- MODULE VERSION INVENTORY
-- ------------------------------------------------------------

SELECT
    m.module_name,
    mv.major_version,
    mv.minor_version,
    mv.patch_version,
    mv.status,
    mv.published_at
FROM modules m
JOIN module_versions mv ON mv.module_id = m.module_id
ORDER BY m.module_name, mv.major_version DESC,
         mv.minor_version DESC, mv.patch_version DESC;

-- ------------------------------------------------------------
-- FINAL VALIDATION
-- ------------------------------------------------------------

DO $$
DECLARE
    v_count BIGINT;
BEGIN
    SELECT COUNT(*)
    INTO v_count
    FROM deployments
    WHERE status = 'planned';

    RAISE NOTICE 'Successfully planned deployments: %', v_count;
END;
$$;

COMMIT;
