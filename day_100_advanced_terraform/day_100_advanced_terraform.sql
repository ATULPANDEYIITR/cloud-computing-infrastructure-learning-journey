/*
 * Advanced Terraform Infrastructure Governance Database
 *
 * PostgreSQL 15+
 *
 * Models:
 * - Repositories and infrastructure projects
 * - Terraform workspaces
 * - Providers and versions
 * - Resource dependencies
 * - Resource configuration and state
 * - Lifecycle rules
 * - Provisioners
 * - Dynamic block definitions and entries
 * - Plans and plan operations
 * - Apply operations and failures
 * - State revision tracking
 * - Governance policies
 * - Audit history
 *
 * Execute as a database owner or authorized administrator.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS terraform_governance;

SET search_path TO terraform_governance, public;

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ------------------------------------------------------------
-- ENUMERATED DOMAIN TYPES
-- ------------------------------------------------------------

CREATE TYPE workspace_kind AS ENUM (
    'default',
    'named'
);

CREATE TYPE resource_state AS ENUM (
    'planned',
    'creating',
    'created',
    'updated',
    'replaced',
    'destroyed',
    'failed'
);

CREATE TYPE operation_action AS ENUM (
    'create',
    'update',
    'replace',
    'no_op',
    'destroy'
);

CREATE TYPE plan_status AS ENUM (
    'draft',
    'approved',
    'applying',
    'applied',
    'failed',
    'cancelled'
);

CREATE TYPE provisioner_phase AS ENUM (
    'create',
    'destroy'
);

CREATE TYPE provisioner_status AS ENUM (
    'pending',
    'running',
    'succeeded',
    'failed'
);

CREATE TYPE check_status AS ENUM (
    'pending',
    'passed',
    'failed',
    'skipped'
);

CREATE TYPE governance_decision AS ENUM (
    'allowed',
    'denied',
    'requires_approval'
);

-- ------------------------------------------------------------
-- ORGANIZATION AND PROJECTS
-- ------------------------------------------------------------

CREATE TABLE organizations (
    organization_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(150) NOT NULL UNIQUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT organization_name_nonempty
        CHECK (length(trim(name)) > 0)
);

CREATE TABLE projects (
    project_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id UUID NOT NULL
        REFERENCES organizations(organization_id),
    name VARCHAR(150) NOT NULL,
    description TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (organization_id, name)
);

CREATE TABLE repositories (
    repository_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    project_id UUID NOT NULL REFERENCES projects(project_id),
    name VARCHAR(150) NOT NULL,
    default_branch VARCHAR(100) NOT NULL DEFAULT 'main',
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (project_id, name),

    CHECK (length(trim(default_branch)) > 0)
);

-- ------------------------------------------------------------
-- PROVIDER REGISTRY
-- ------------------------------------------------------------

CREATE TABLE providers (
    provider_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    provider_name VARCHAR(100) NOT NULL,
    provider_source VARCHAR(255) NOT NULL,
    version_constraint VARCHAR(100) NOT NULL,
    lockfile_version VARCHAR(100),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (provider_source, version_constraint)
);

-- ------------------------------------------------------------
-- WORKSPACES
-- ------------------------------------------------------------

CREATE TABLE workspaces (
    workspace_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    repository_id UUID NOT NULL
        REFERENCES repositories(repository_id),
    workspace_name VARCHAR(64) NOT NULL,
    workspace_type workspace_kind NOT NULL DEFAULT 'named',
    state_revision BIGINT NOT NULL DEFAULT 0,
    state_serial BIGINT NOT NULL DEFAULT 0,
    locked BOOLEAN NOT NULL DEFAULT FALSE,
    state_checksum CHAR(64),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (repository_id, workspace_name),

    CHECK (state_revision >= 0),
    CHECK (state_serial >= 0),
    CHECK (workspace_name ~ '^[A-Za-z0-9_-]+$'),
    CHECK (
        state_checksum IS NULL OR
        state_checksum ~ '^[0-9a-f]{64}$'
    )
);

CREATE INDEX idx_workspaces_repository
    ON workspaces(repository_id);

-- ------------------------------------------------------------
-- RESOURCE DEFINITIONS
-- ------------------------------------------------------------

CREATE TABLE infrastructure_resources (
    resource_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id UUID NOT NULL
        REFERENCES workspaces(workspace_id),
    resource_address VARCHAR(255) NOT NULL,
    resource_type VARCHAR(150) NOT NULL,
    configuration JSONB NOT NULL DEFAULT '{}'::jsonb,
    state_data JSONB NOT NULL DEFAULT '{}'::jsonb,
    current_state resource_state NOT NULL DEFAULT 'planned',
    state_version BIGINT NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (workspace_id, resource_address),

    CHECK (jsonb_typeof(configuration) = 'object'),
    CHECK (jsonb_typeof(state_data) = 'object'),
    CHECK (state_version >= 0),
    CHECK (length(trim(resource_type)) > 0)
);

CREATE INDEX idx_resources_workspace_state
    ON infrastructure_resources(workspace_id, current_state);

CREATE INDEX idx_resources_configuration
    ON infrastructure_resources USING GIN(configuration);

CREATE TABLE resource_dependencies (
    workspace_id UUID NOT NULL,
    resource_id UUID NOT NULL
        REFERENCES infrastructure_resources(resource_id),
    dependency_id UUID NOT NULL
        REFERENCES infrastructure_resources(resource_id),
    dependency_type VARCHAR(30) NOT NULL DEFAULT 'implicit',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    PRIMARY KEY (resource_id, dependency_id),

    CHECK (resource_id <> dependency_id),
    CHECK (
        dependency_type IN ('implicit', 'explicit', 'data_source')
    )
);

CREATE INDEX idx_resource_dependencies_parent
    ON resource_dependencies(dependency_id);

-- ------------------------------------------------------------
-- LIFECYCLE RULES
-- ------------------------------------------------------------

CREATE TABLE lifecycle_policies (
    lifecycle_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    resource_id UUID NOT NULL UNIQUE
        REFERENCES infrastructure_resources(resource_id),
    create_before_destroy BOOLEAN NOT NULL DEFAULT FALSE,
    prevent_destroy BOOLEAN NOT NULL DEFAULT FALSE,
    ignore_changes JSONB NOT NULL DEFAULT '[]'::jsonb,
    replace_triggered_by JSONB NOT NULL DEFAULT '[]'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (jsonb_typeof(ignore_changes) = 'array'),
    CHECK (jsonb_typeof(replace_triggered_by) = 'array')
);

-- ------------------------------------------------------------
-- PROVISIONERS
-- ------------------------------------------------------------

CREATE TABLE provisioners (
    provisioner_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    resource_id UUID NOT NULL
        REFERENCES infrastructure_resources(resource_id),
    provisioner_name VARCHAR(100) NOT NULL,
    phase provisioner_phase NOT NULL,
    command_reference TEXT NOT NULL,
    status provisioner_status NOT NULL DEFAULT 'pending',
    exit_code INTEGER,
    started_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    error_message TEXT,

    CHECK (length(trim(provisioner_name)) > 0),
    CHECK (length(trim(command_reference)) > 0),
    CHECK (
        completed_at IS NULL OR started_at IS NOT NULL
    ),
    CHECK (
        status <> 'succeeded' OR exit_code = 0
    )
);

CREATE INDEX idx_provisioners_resource_phase
    ON provisioners(resource_id, phase, status);

-- ------------------------------------------------------------
-- DYNAMIC BLOCKS
-- ------------------------------------------------------------

CREATE TABLE dynamic_blocks (
    dynamic_block_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    resource_id UUID NOT NULL
        REFERENCES infrastructure_resources(resource_id),
    block_name VARCHAR(100) NOT NULL,
    iterator_name VARCHAR(100) NOT NULL DEFAULT 'each',
    max_entries INTEGER NOT NULL DEFAULT 1000,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (resource_id, block_name),

    CHECK (max_entries BETWEEN 1 AND 10000)
);

CREATE TABLE dynamic_block_entries (
    entry_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    dynamic_block_id UUID NOT NULL
        REFERENCES dynamic_blocks(dynamic_block_id)
        ON DELETE CASCADE,
    entry_index INTEGER NOT NULL,
    content JSONB NOT NULL,

    UNIQUE (dynamic_block_id, entry_index),

    CHECK (entry_index >= 0),
    CHECK (jsonb_typeof(content) = 'object')
);

CREATE INDEX idx_dynamic_entries_block
    ON dynamic_block_entries(dynamic_block_id, entry_index);

-- ------------------------------------------------------------
-- PLANS AND OPERATIONS
-- ------------------------------------------------------------

CREATE TABLE terraform_plans (
    plan_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id UUID NOT NULL REFERENCES workspaces(workspace_id),
    plan_number BIGINT NOT NULL,
    status plan_status NOT NULL DEFAULT 'draft',
    configuration_hash CHAR(64) NOT NULL,
    state_revision BIGINT NOT NULL,
    created_by VARCHAR(150) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    approved_by VARCHAR(150),
    approved_at TIMESTAMPTZ,
    applied_at TIMESTAMPTZ,
    failure_reason TEXT,

    UNIQUE (workspace_id, plan_number),

    CHECK (plan_number > 0),
    CHECK (state_revision >= 0),
    CHECK (configuration_hash ~ '^[0-9a-f]{64}$'),
    CHECK (
        approved_at IS NULL OR approved_by IS NOT NULL
    )
);

CREATE INDEX idx_plans_workspace_status
    ON terraform_plans(workspace_id, status, created_at DESC);

CREATE TABLE plan_operations (
    operation_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    plan_id UUID NOT NULL
        REFERENCES terraform_plans(plan_id) ON DELETE CASCADE,
    resource_id UUID NOT NULL
        REFERENCES infrastructure_resources(resource_id),
    action operation_action NOT NULL,
    before_configuration JSONB,
    after_configuration JSONB,
    reason TEXT NOT NULL,
    execution_order INTEGER NOT NULL,

    UNIQUE (plan_id, resource_id),
    UNIQUE (plan_id, execution_order),

    CHECK (execution_order >= 0)
);

-- ------------------------------------------------------------
-- AUTOMATED STATUS CHECKS
-- ------------------------------------------------------------

CREATE TABLE status_checks (
    check_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    plan_id UUID NOT NULL
        REFERENCES terraform_plans(plan_id) ON DELETE CASCADE,
    check_name VARCHAR(150) NOT NULL,
    check_status check_status NOT NULL DEFAULT 'pending',
    result JSONB NOT NULL DEFAULT '{}'::jsonb,
    executed_at TIMESTAMPTZ,
    duration_ms INTEGER,

    UNIQUE (plan_id, check_name),

    CHECK (duration_ms IS NULL OR duration_ms >= 0),
    CHECK (jsonb_typeof(result) = 'object')
);

CREATE INDEX idx_status_checks_plan_status
    ON status_checks(plan_id, check_status);

-- ------------------------------------------------------------
-- GOVERNANCE AND APPROVAL
-- ------------------------------------------------------------

CREATE TABLE governance_policies (
    policy_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id UUID NOT NULL
        REFERENCES organizations(organization_id),
    policy_name VARCHAR(150) NOT NULL,
    description TEXT NOT NULL,
    policy_definition JSONB NOT NULL,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (organization_id, policy_name),

    CHECK (jsonb_typeof(policy_definition) = 'object')
);

CREATE TABLE plan_approvals (
    approval_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    plan_id UUID NOT NULL
        REFERENCES terraform_plans(plan_id) ON DELETE CASCADE,
    reviewer VARCHAR(150) NOT NULL,
    decision governance_decision NOT NULL,
    reason TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (plan_id, reviewer)
);

-- ------------------------------------------------------------
-- AUDIT LOG
-- ------------------------------------------------------------

CREATE TABLE audit_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    workspace_id UUID REFERENCES workspaces(workspace_id),
    event_type VARCHAR(100) NOT NULL,
    subject VARCHAR(255) NOT NULL,
    details JSONB NOT NULL DEFAULT '{}'::jsonb,
    occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    actor VARCHAR(150) NOT NULL DEFAULT CURRENT_USER,

    CHECK (jsonb_typeof(details) = 'object')
);

CREATE INDEX idx_audit_workspace_time
    ON audit_events(workspace_id, occurred_at DESC);

-- ------------------------------------------------------------
-- INTEGRITY FUNCTIONS
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_resource_dependency()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    source_workspace UUID;
    target_workspace UUID;
BEGIN
    SELECT workspace_id
    INTO source_workspace
    FROM infrastructure_resources
    WHERE resource_id = NEW.resource_id;

    SELECT workspace_id
    INTO target_workspace
    FROM infrastructure_resources
    WHERE resource_id = NEW.dependency_id;

    IF source_workspace IS NULL OR target_workspace IS NULL THEN
        RAISE EXCEPTION 'Dependency references an unknown resource';
    END IF;

    IF source_workspace <> target_workspace THEN
        RAISE EXCEPTION
            'Cross-workspace resource dependencies are prohibited';
    END IF;

    NEW.workspace_id := source_workspace;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_resource_dependency
BEFORE INSERT OR UPDATE
ON resource_dependencies
FOR EACH ROW
EXECUTE FUNCTION validate_resource_dependency();

CREATE OR REPLACE FUNCTION validate_dynamic_entry_limit()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    maximum_entries INTEGER;
    existing_count INTEGER;
BEGIN
    SELECT max_entries
    INTO maximum_entries
    FROM dynamic_blocks
    WHERE dynamic_block_id = NEW.dynamic_block_id
    FOR UPDATE;

    IF maximum_entries IS NULL THEN
        RAISE EXCEPTION 'Dynamic block does not exist';
    END IF;

    SELECT COUNT(*)
    INTO existing_count
    FROM dynamic_block_entries
    WHERE dynamic_block_id = NEW.dynamic_block_id
      AND entry_id <> COALESCE(NEW.entry_id, gen_random_uuid());

    IF existing_count >= maximum_entries THEN
        RAISE EXCEPTION
            'Dynamic block exceeds maximum entries: %',
            maximum_entries;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_dynamic_entry_limit
BEFORE INSERT OR UPDATE
ON dynamic_block_entries
FOR EACH ROW
EXECUTE FUNCTION validate_dynamic_entry_limit();

CREATE OR REPLACE FUNCTION prevent_protected_resource_deletion()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    blocked BOOLEAN;
BEGIN
    SELECT prevent_destroy
    INTO blocked
    FROM lifecycle_policies
    WHERE resource_id = OLD.resource_id;

    IF COALESCE(blocked, FALSE) THEN
        RAISE EXCEPTION
            'prevent_destroy blocks deletion of resource %',
            OLD.resource_id;
    END IF;

    RETURN OLD;
END;
$$;

CREATE TRIGGER trg_prevent_resource_deletion
BEFORE DELETE
ON infrastructure_resources
FOR EACH ROW
EXECUTE FUNCTION prevent_protected_resource_deletion();

CREATE OR REPLACE FUNCTION prevent_resource_state_downgrade()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.state_version < OLD.state_version THEN
        RAISE EXCEPTION
            'Resource state version cannot decrease';
    END IF;

    NEW.updated_at := NOW();

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_resource_state_version
BEFORE UPDATE
ON infrastructure_resources
FOR EACH ROW
EXECUTE FUNCTION prevent_resource_state_downgrade();

-- ------------------------------------------------------------
-- WORKSPACE LOCKING
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION acquire_workspace_lock(
    p_workspace UUID
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    affected INTEGER;
BEGIN
    UPDATE workspaces
    SET locked = TRUE,
        updated_at = NOW()
    WHERE workspace_id = p_workspace
      AND locked = FALSE;

    GET DIAGNOSTICS affected = ROW_COUNT;

    RETURN affected = 1;
END;
$$;

CREATE OR REPLACE FUNCTION release_workspace_lock(
    p_workspace UUID
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE workspaces
    SET locked = FALSE,
        updated_at = NOW()
    WHERE workspace_id = p_workspace;
END;
$$;

-- ------------------------------------------------------------
-- PLAN ELIGIBILITY
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION evaluate_plan_eligibility(
    p_plan UUID
)
RETURNS TABLE (
    eligible BOOLEAN,
    failed_checks BIGINT,
    pending_checks BIGINT,
    approvals_received BIGINT,
    approval_required BIGINT,
    state_is_current BOOLEAN,
    rejection_reason TEXT
)
LANGUAGE plpgsql
AS $$
DECLARE
    plan_record terraform_plans%ROWTYPE;
    current_revision BIGINT;
    failed_count BIGINT;
    pending_count BIGINT;
    approval_count BIGINT;
    required_count BIGINT := 1;
    current_state BOOLEAN;
BEGIN
    SELECT *
    INTO plan_record
    FROM terraform_plans
    WHERE plan_id = p_plan;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Unknown plan: %', p_plan;
    END IF;

    SELECT state_revision
    INTO current_revision
    FROM workspaces
    WHERE workspace_id = plan_record.workspace_id;

    SELECT
        COUNT(*) FILTER (
            WHERE check_status = 'failed'
        ),
        COUNT(*) FILTER (
            WHERE check_status = 'pending'
        )
    INTO failed_count, pending_count
    FROM status_checks
    WHERE plan_id = p_plan;

    SELECT COUNT(*)
    INTO approval_count
    FROM plan_approvals
    WHERE plan_id = p_plan
      AND decision = 'allowed';

    current_state := (
        current_revision = plan_record.state_revision
    );

    RETURN QUERY
    SELECT
        (
            failed_count = 0
            AND pending_count = 0
            AND approval_count >= required_count
            AND current_state
            AND plan_record.status IN ('approved', 'draft')
        ),
        failed_count,
        pending_count,
        approval_count,
        required_count,
        current_state,
        CASE
            WHEN failed_count > 0 THEN 'Failed status checks'
            WHEN pending_count > 0 THEN 'Pending status checks'
            WHEN approval_count < required_count THEN 'Approval required'
            WHEN NOT current_state THEN 'Workspace state is stale'
            WHEN plan_record.status NOT IN ('approved', 'draft')
                THEN 'Invalid plan status'
            ELSE NULL
        END;
END;
$$;

-- ------------------------------------------------------------
-- APPLY OPERATION
-- ------------------------------------------------------------

CREATE OR REPLACE PROCEDURE apply_terraform_plan(
    p_plan UUID
)
LANGUAGE plpgsql
AS $$
DECLARE
    plan_record terraform_plans%ROWTYPE;
    workspace_id_value UUID;
    eligibility RECORD;
    operation RECORD;
    next_version BIGINT;
BEGIN
    SELECT *
    INTO plan_record
    FROM terraform_plans
    WHERE plan_id = p_plan
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Plan does not exist';
    END IF;

    workspace_id_value := plan_record.workspace_id;

    IF NOT acquire_workspace_lock(workspace_id_value) THEN
        RAISE EXCEPTION 'Workspace is locked';
    END IF;

    BEGIN
        SELECT *
        INTO eligibility
        FROM evaluate_plan_eligibility(p_plan);

        IF NOT eligibility.eligible THEN
            RAISE EXCEPTION
                'Plan is ineligible: %',
                eligibility.rejection_reason;
        END IF;

        UPDATE terraform_plans
        SET status = 'applying'
        WHERE plan_id = p_plan;

        FOR operation IN
            SELECT *
            FROM plan_operations
            WHERE plan_id = p_plan
            ORDER BY execution_order
            FOR UPDATE
        LOOP
            IF operation.action = 'no_op' THEN
                CONTINUE;
            END IF;

            SELECT state_version + 1
            INTO next_version
            FROM infrastructure_resources
            WHERE resource_id = operation.resource_id
            FOR UPDATE;

            UPDATE infrastructure_resources
            SET
                current_state = CASE operation.action
                    WHEN 'create' THEN 'created'::resource_state
                    WHEN 'update' THEN 'updated'::resource_state
                    WHEN 'replace' THEN 'replaced'::resource_state
                    WHEN 'destroy' THEN 'destroyed'::resource_state
                    ELSE current_state
                END,
                configuration = COALESCE(
                    operation.after_configuration,
                    configuration
                ),
                state_version = next_version,
                updated_at = NOW()
            WHERE resource_id = operation.resource_id;
        END LOOP;

        UPDATE workspaces
        SET state_revision = state_revision + 1,
            state_serial = state_serial + 1
        WHERE workspace_id = workspace_id_value;

        UPDATE terraform_plans
        SET status = 'applied',
            applied_at = NOW()
        WHERE plan_id = p_plan;

        INSERT INTO audit_events (
            workspace_id,
            event_type,
            subject,
            details
        )
        VALUES (
            workspace_id_value,
            'PLAN_APPLIED',
            p_plan::TEXT,
            jsonb_build_object(
                'operation_count',
                (
                    SELECT COUNT(*)
                    FROM plan_operations
                    WHERE plan_id = p_plan
                )
            )
        );

        PERFORM release_workspace_lock(workspace_id_value);

    EXCEPTION WHEN OTHERS THEN
        UPDATE terraform_plans
        SET status = 'failed',
            failure_reason = SQLERRM
        WHERE plan_id = p_plan;

        PERFORM release_workspace_lock(workspace_id_value);

        INSERT INTO audit_events (
            workspace_id,
            event_type,
            subject,
            details
        )
        VALUES (
            workspace_id_value,
            'PLAN_FAILED',
            p_plan::TEXT,
            jsonb_build_object('error', SQLERRM)
        );

        RAISE;
    END;
END;
$$;

-- ------------------------------------------------------------
-- REPORTING VIEWS
-- ------------------------------------------------------------

CREATE OR REPLACE VIEW workspace_resource_report AS
SELECT
    w.workspace_id,
    r.repository_id,
    w.workspace_name,
    ir.resource_address,
    ir.resource_type,
    ir.current_state,
    ir.state_version,
    COALESCE(lp.prevent_destroy, FALSE) AS prevent_destroy,
    COALESCE(lp.create_before_destroy, FALSE)
        AS create_before_destroy,
    ir.updated_at
FROM workspaces w
JOIN repositories r
    ON r.repository_id = w.repository_id
LEFT JOIN infrastructure_resources ir
    ON ir.workspace_id = w.workspace_id
LEFT JOIN lifecycle_policies lp
    ON lp.resource_id = ir.resource_id;

CREATE OR REPLACE VIEW plan_check_report AS
SELECT
    p.plan_id,
    p.plan_number,
    p.status,
    p.created_by,
    COUNT(sc.check_id) AS total_checks,
    COUNT(*) FILTER (
        WHERE sc.check_status = 'passed'
    ) AS passed_checks,
    COUNT(*) FILTER (
        WHERE sc.check_status = 'failed'
    ) AS failed_checks,
    COUNT(*) FILTER (
        WHERE sc.check_status = 'pending'
    ) AS pending_checks
FROM terraform_plans p
LEFT JOIN status_checks sc
    ON sc.plan_id = p.plan_id
GROUP BY
    p.plan_id,
    p.plan_number,
    p.status,
    p.created_by;

-- ------------------------------------------------------------
-- RECURSIVE DEPENDENCY REPORT
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION get_resource_dependency_tree(
    p_resource UUID
)
RETURNS TABLE (
    resource_id UUID,
    resource_address VARCHAR,
    dependency_depth INTEGER,
    dependency_path UUID[]
)
LANGUAGE sql
STABLE
AS $$
    WITH RECURSIVE dependency_tree AS (
        SELECT
            r.resource_id,
            r.resource_address,
            0 AS depth,
            ARRAY[r.resource_id] AS path
        FROM infrastructure_resources r
        WHERE r.resource_id = p_resource

        UNION ALL

        SELECT
            dependency.resource_id,
            dependency.resource_address,
            tree.depth + 1,
            tree.path || dependency.resource_id
        FROM dependency_tree tree
        JOIN resource_dependencies rd
            ON rd.resource_id = tree.resource_id
        JOIN infrastructure_resources dependency
            ON dependency.resource_id = rd.dependency_id
        WHERE NOT dependency.resource_id = ANY(tree.path)
    )
    SELECT
        resource_id,
        resource_address,
        depth,
        path
    FROM dependency_tree;
$$;

-- ------------------------------------------------------------
-- SAMPLE DATA
-- ------------------------------------------------------------

INSERT INTO organizations (name)
VALUES ('Infrastructure Engineering');

INSERT INTO projects (
    organization_id,
    name,
    description
)
SELECT
    organization_id,
    'cloud-platform',
    'Multi-environment cloud infrastructure'
FROM organizations
WHERE name = 'Infrastructure Engineering';

INSERT INTO repositories (
    project_id,
    name,
    default_branch
)
SELECT
    project_id,
    'terraform-platform',
    'main'
FROM projects
WHERE name = 'cloud-platform';

INSERT INTO providers (
    provider_name,
    provider_source,
    version_constraint,
    lockfile_version
)
VALUES
(
    'AWS',
    'hashicorp/aws',
    '~> 5.0',
    '5.80.0'
),
(
    'Random',
    'hashicorp/random',
    '~> 3.0',
    '3.6.3'
);

INSERT INTO workspaces (
    repository_id,
    workspace_name,
    workspace_type,
    state_revision
)
SELECT
    repository_id,
    'development',
    'named',
    0
FROM repositories
WHERE name = 'terraform-platform';

INSERT INTO workspaces (
    repository_id,
    workspace_name,
    workspace_type,
    state_revision
)
SELECT
    repository_id,
    'production',
    'named',
    0
FROM repositories
WHERE name = 'terraform-platform';

-- Development resources.

INSERT INTO infrastructure_resources (
    workspace_id,
    resource_address,
    resource_type,
    configuration,
    state_data,
    current_state
)
SELECT
    workspace_id,
    'aws_vpc.main',
    'aws_vpc',
    '{"cidr_block":"10.0.0.0/16"}'::jsonb,
    '{"id":"vpc-dev-001"}'::jsonb,
    'created'
FROM workspaces
WHERE workspace_name = 'development';

INSERT INTO infrastructure_resources (
    workspace_id,
    resource_address,
    resource_type,
    configuration,
    state_data,
    current_state
)
SELECT
    workspace_id,
    'aws_subnet.application',
    'aws_subnet',
    '{"cidr_block":"10.0.1.0/24"}'::jsonb,
    '{"id":"subnet-dev-001"}'::jsonb,
    'created'
FROM workspaces
WHERE workspace_name = 'development';

INSERT INTO infrastructure_resources (
    workspace_id,
    resource_address,
    resource_type,
    configuration,
    state_data,
    current_state
)
SELECT
    workspace_id,
    'aws_instance.application',
    'aws_instance',
    '{
        "instance_type":"t3.small",
        "ami_id":"ami-initial",
        "monitoring":false
    }'::jsonb,
    '{"id":"instance-dev-001"}'::jsonb,
    'created'
FROM workspaces
WHERE workspace_name = 'development';

-- Production network resource.

INSERT INTO infrastructure_resources (
    workspace_id,
    resource_address,
    resource_type,
    configuration,
    state_data,
    current_state
)
SELECT
    workspace_id,
    'aws_vpc.main',
    'aws_vpc',
    '{"cidr_block":"10.10.0.0/16"}'::jsonb,
    '{"id":"vpc-prod-001"}'::jsonb,
    'created'
FROM workspaces
WHERE workspace_name = 'production';

-- Dependencies.

INSERT INTO resource_dependencies (
    resource_id,
    dependency_id
)
SELECT child.resource_id, parent.resource_id
FROM infrastructure_resources child
JOIN infrastructure_resources parent
    ON parent.workspace_id = child.workspace_id
WHERE child.resource_address = 'aws_subnet.application'
  AND parent.resource_address = 'aws_vpc.main';

INSERT INTO resource_dependencies (
    resource_id,
    dependency_id
)
SELECT child.resource_id, parent.resource_id
FROM infrastructure_resources child
JOIN infrastructure_resources parent
    ON parent.workspace_id = child.workspace_id
WHERE child.resource_address = 'aws_instance.application'
  AND parent.resource_address = 'aws_subnet.application';

-- Lifecycle configurations.

INSERT INTO lifecycle_policies (
    resource_id,
    prevent_destroy,
    create_before_destroy,
    ignore_changes,
    replace_triggered_by
)
SELECT
    resource_id,
    TRUE,
    FALSE,
    '[]'::jsonb,
    '[]'::jsonb
FROM infrastructure_resources
WHERE resource_address = 'aws_vpc.main'
  AND workspace_id = (
      SELECT workspace_id
      FROM workspaces
      WHERE workspace_name = 'development'
  );

INSERT INTO lifecycle_policies (
    resource_id,
    prevent_destroy,
    create_before_destroy,
    ignore_changes,
    replace_triggered_by
)
SELECT
    resource_id,
    FALSE,
    TRUE,
    '["monitoring"]'::jsonb,
    '["ami_id"]'::jsonb
FROM infrastructure_resources
WHERE resource_address = 'aws_instance.application';

-- Provisioner configuration.

INSERT INTO provisioners (
    resource_id,
    provisioner_name,
    phase,
    command_reference,
    status
)
SELECT
    resource_id,
    'application-bootstrap',
    'create',
    'bootstrap-application-v1',
    'succeeded'
FROM infrastructure_resources
WHERE resource_address = 'aws_instance.application'
  AND workspace_id = (
      SELECT workspace_id
      FROM workspaces
      WHERE workspace_name = 'development'
  );

-- Dynamic ingress block.

INSERT INTO dynamic_blocks (
    resource_id,
    block_name,
    iterator_name,
    max_entries
)
SELECT
    resource_id,
    'ingress',
    'rule',
    10
FROM infrastructure_resources
WHERE resource_address = 'aws_instance.application'
  AND workspace_id = (
      SELECT workspace_id
      FROM workspaces
      WHERE workspace_name = 'development'
  );

INSERT INTO dynamic_block_entries (
    dynamic_block_id,
    entry_index,
    content
)
SELECT
    dynamic_block_id,
    0,
    '{
        "from_port":443,
        "to_port":443,
        "protocol":"tcp"
    }'::jsonb
FROM dynamic_blocks
WHERE block_name = 'ingress';

INSERT INTO dynamic_block_entries (
    dynamic_block_id,
    entry_index,
    content
)
SELECT
    dynamic_block_id,
    1,
    '{
        "from_port":8080,
        "to_port":8080,
        "protocol":"tcp"
    }'::jsonb
FROM dynamic_blocks
WHERE block_name = 'ingress';

-- Governance policies.

INSERT INTO governance_policies (
    organization_id,
    policy_name,
    description,
    policy_definition
)
SELECT
    organization_id,
    'production-protection',
    'Restrict destructive production infrastructure changes',
    '{
        "prevent_destroy_required":true,
        "approval_required":2,
        "require_passing_checks":true,
        "restrict_direct_state_changes":true
    }'::jsonb
FROM organizations
WHERE name = 'Infrastructure Engineering';

-- Plan record.

INSERT INTO terraform_plans (
    workspace_id,
    plan_number,
    status,
    configuration_hash,
    state_revision,
    created_by
)
SELECT
    workspace_id,
    1,
    'draft',
    encode(
        digest('development-plan-001', 'sha256'),
        'hex'
    ),
    state_revision,
    'infrastructure-engineer'
FROM workspaces
WHERE workspace_name = 'development';

-- A valid sample check and a failed sample check belong to
-- different plans so each plan has a distinct evaluation outcome.

INSERT INTO status_checks (
    plan_id,
    check_name,
    check_status,
    result,
    executed_at,
    duration_ms
)
SELECT
    plan_id,
    'terraform_validate',
    'passed',
    '{"message":"Configuration valid"}'::jsonb,
    NOW(),
    120
FROM terraform_plans
WHERE plan_number = 1;

INSERT INTO plan_approvals (
    plan_id,
    reviewer,
    decision,
    reason
)
SELECT
    plan_id,
    'platform-lead',
    'allowed',
    'Development configuration reviewed'
FROM terraform_plans
WHERE plan_number = 1;

INSERT INTO plan_operations (
    plan_id,
    resource_id,
    action,
    before_configuration,
    after_configuration,
    reason,
    execution_order
)
SELECT
    p.plan_id,
    r.resource_id,
    'no_op',
    r.configuration,
    r.configuration,
    'Resource already matches desired configuration',
    0
FROM terraform_plans p
JOIN infrastructure_resources r
    ON r.workspace_id = p.workspace_id
WHERE p.plan_number = 1
  AND r.resource_address = 'aws_vpc.main';

-- ------------------------------------------------------------
-- RETRIEVAL QUERIES
-- ------------------------------------------------------------

SELECT
    workspace_name,
    resource_address,
    resource_type,
    current_state,
    prevent_destroy,
    create_before_destroy
FROM workspace_resource_report
ORDER BY workspace_name, resource_address;

SELECT
    p.plan_id,
    p.plan_number,
    p.status,
    p.created_by,
    p.state_revision
FROM terraform_plans p
ORDER BY p.created_at DESC;

-- ------------------------------------------------------------
-- DYNAMIC BLOCK REPORT
-- ------------------------------------------------------------

SELECT
    r.resource_address,
    db.block_name,
    entry.entry_index,
    entry.content
FROM dynamic_blocks db
JOIN infrastructure_resources r
    ON r.resource_id = db.resource_id
JOIN dynamic_block_entries entry
    ON entry.dynamic_block_id = db.dynamic_block_id
ORDER BY
    r.resource_address,
    db.block_name,
    entry.entry_index;

-- ------------------------------------------------------------
-- DEPENDENCY REPORT
-- ------------------------------------------------------------

SELECT *
FROM get_resource_dependency_tree(
    (
        SELECT resource_id
        FROM infrastructure_resources
        WHERE resource_address = 'aws_instance.application'
        LIMIT 1
    )
)
ORDER BY dependency_depth;

-- ------------------------------------------------------------
-- LIFECYCLE EVALUATION
-- ------------------------------------------------------------

SELECT
    r.resource_address,
    lp.create_before_destroy,
    lp.prevent_destroy,
    lp.ignore_changes,
    lp.replace_triggered_by
FROM lifecycle_policies lp
JOIN infrastructure_resources r
    ON r.resource_id = lp.resource_id;

-- ------------------------------------------------------------
-- STATUS CHECK AGGREGATION
-- ------------------------------------------------------------

SELECT *
FROM plan_check_report
ORDER BY plan_number;

-- ------------------------------------------------------------
-- ELIGIBILITY EVALUATION
-- ------------------------------------------------------------

SELECT *
FROM evaluate_plan_eligibility(
    (
        SELECT plan_id
        FROM terraform_plans
        WHERE plan_number = 1
    )
);

-- ------------------------------------------------------------
-- VALIDATION: INVALID CROSS-WORKSPACE DEPENDENCY
-- ------------------------------------------------------------

DO $$
DECLARE
    development_resource UUID;
    production_resource UUID;
BEGIN
    SELECT resource_id
    INTO development_resource
    FROM infrastructure_resources
    WHERE resource_address = 'aws_instance.application';

    SELECT resource_id
    INTO production_resource
    FROM infrastructure_resources
    WHERE resource_address = 'aws_vpc.main'
      AND workspace_id = (
          SELECT workspace_id
          FROM workspaces
          WHERE workspace_name = 'production'
      );

    BEGIN
        INSERT INTO resource_dependencies (
            resource_id,
            dependency_id
        )
        VALUES (
            development_resource,
            production_resource
        );

        RAISE EXCEPTION
            'Expected cross-workspace dependency rejection';

    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE 'Expected cross-workspace%' THEN
            RAISE;
        END IF;

        RAISE NOTICE
            'Expected validation failure: %',
            SQLERRM;
    END;
END;
$$;

-- ------------------------------------------------------------
-- VALIDATION: prevent_destroy
-- ------------------------------------------------------------

DO $$
DECLARE
    protected_resource UUID;
BEGIN
    SELECT resource_id
    INTO protected_resource
    FROM infrastructure_resources
    WHERE resource_address = 'aws_vpc.main'
      AND workspace_id = (
          SELECT workspace_id
          FROM workspaces
          WHERE workspace_name = 'development'
      );

    BEGIN
        DELETE FROM infrastructure_resources
        WHERE resource_id = protected_resource;

        RAISE EXCEPTION
            'Expected prevent_destroy rejection';

    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE 'Expected prevent_destroy%' THEN
            RAISE;
        END IF;

        RAISE NOTICE
            'Expected lifecycle rejection: %',
            SQLERRM;
    END;
END;
$$;

-- ------------------------------------------------------------
-- FAILURE SIMULATION
-- ------------------------------------------------------------

INSERT INTO terraform_plans (
    workspace_id,
    plan_number,
    status,
    configuration_hash,
    state_revision,
    created_by
)
SELECT
    workspace_id,
    2,
    'draft',
    encode(
        digest('failed-plan-002', 'sha256'),
        'hex'
    ),
    state_revision,
    'infrastructure-engineer'
FROM workspaces
WHERE workspace_name = 'development';

INSERT INTO status_checks (
    plan_id,
    check_name,
    check_status,
    result,
    executed_at,
    duration_ms
)
SELECT
    plan_id,
    'terraform_validate',
    'failed',
    '{"error":"Invalid provider configuration"}'::jsonb,
    NOW(),
    45
FROM terraform_plans
WHERE plan_number = 2;

INSERT INTO plan_approvals (
    plan_id,
    reviewer,
    decision,
    reason
)
SELECT
    plan_id,
    'platform-lead',
    'allowed',
    'Review completed'
FROM terraform_plans
WHERE plan_number = 2;

SELECT
    p.plan_number,
    eligibility.eligible,
    eligibility.failed_checks,
    eligibility.rejection_reason
FROM terraform_plans p
CROSS JOIN LATERAL evaluate_plan_eligibility(p.plan_id)
    AS eligibility
WHERE p.plan_number = 2;

-- ------------------------------------------------------------
-- APPLY VALIDATION
-- ------------------------------------------------------------

DO $$
DECLARE
    valid_plan UUID;
BEGIN
    SELECT plan_id
    INTO valid_plan
    FROM terraform_plans
    WHERE plan_number = 1;

    CALL apply_terraform_plan(valid_plan);

    RAISE NOTICE 'Valid plan applied successfully';
END;
$$;

-- ------------------------------------------------------------
-- FINAL REPORTS
-- ------------------------------------------------------------

SELECT
    workspace_name,
    state_revision,
    state_serial,
    locked
FROM workspaces
ORDER BY workspace_name;

SELECT
    plan_number,
    status,
    failure_reason,
    created_at,
    applied_at
FROM terraform_plans
ORDER BY plan_number;

SELECT
    event_type,
    subject,
    details,
    occurred_at,
    actor
FROM audit_events
ORDER BY event_id;

COMMIT;
