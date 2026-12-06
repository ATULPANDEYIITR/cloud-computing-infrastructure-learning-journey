/*
 * TERRAFORM FUNDAMENTALS
 *
 * PostgreSQL 15+
 *
 * Domain:
 * Providers -> Resources -> Variables -> Outputs
 * -> Execution Runs -> Plans -> State -> Governance
 *
 * This database records Terraform execution metadata.
 * It does not replace Terraform's native state backend.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS terraform_lab;

SET search_path TO terraform_lab, public;

-- =========================================================
-- 1. ENUMERATED DOMAIN TYPES
-- =========================================================

CREATE TYPE provider_status AS ENUM (
    'ACTIVE',
    'DISABLED'
);

CREATE TYPE resource_status AS ENUM (
    'PLANNED',
    'CREATED',
    'UPDATED',
    'DESTROYED',
    'FAILED'
);

CREATE TYPE run_status AS ENUM (
    'QUEUED',
    'INITIALIZING',
    'VALIDATING',
    'PLANNING',
    'AWAITING_APPROVAL',
    'APPLYING',
    'SUCCEEDED',
    'FAILED',
    'CANCELLED',
    'DESTROYING'
);

CREATE TYPE run_action AS ENUM (
    'PLAN',
    'APPLY',
    'DESTROY'
);

CREATE TYPE variable_type AS ENUM (
    'STRING',
    'NUMBER',
    'BOOLEAN',
    'LIST',
    'MAP'
);

CREATE TYPE plan_action AS ENUM (
    'CREATE',
    'UPDATE',
    'DELETE',
    'NO_OP'
);

CREATE TYPE approval_status AS ENUM (
    'PENDING',
    'APPROVED',
    'REJECTED',
    'REVOKED'
);

CREATE TYPE check_status AS ENUM (
    'PENDING',
    'PASSED',
    'FAILED',
    'SKIPPED'
);

-- =========================================================
-- 2. USERS AND PROJECTS
-- =========================================================

CREATE TABLE users (
    user_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    username VARCHAR(80) NOT NULL UNIQUE,
    email VARCHAR(254) NOT NULL UNIQUE,
    role VARCHAR(30) NOT NULL
        CHECK (role IN (
            'ADMIN',
            'ENGINEER',
            'REVIEWER',
            'AUDITOR'
        )),
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE projects (
    project_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_name VARCHAR(120) NOT NULL UNIQUE,
    environment VARCHAR(30) NOT NULL
        CHECK (environment IN (
            'DEVELOPMENT',
            'STAGING',
            'PRODUCTION'
        )),
    owner_id BIGINT NOT NULL REFERENCES users(user_id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- =========================================================
-- 3. PROVIDERS
-- =========================================================

CREATE TABLE providers (
    provider_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    provider_name VARCHAR(80) NOT NULL,
    provider_version VARCHAR(30) NOT NULL,
    source_address VARCHAR(255) NOT NULL,
    status provider_status NOT NULL DEFAULT 'ACTIVE',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_provider_version
        UNIQUE(provider_name, provider_version)
);

-- =========================================================
-- 4. REPOSITORIES AND CONFIGURATION FILES
-- =========================================================

CREATE TABLE repositories (
    repository_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT NOT NULL REFERENCES projects(project_id),
    repository_name VARCHAR(150) NOT NULL,
    default_branch VARCHAR(100) NOT NULL DEFAULT 'main',
    remote_url TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(project_id, repository_name)
);

CREATE TABLE configuration_files (
    configuration_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id),
    file_path TEXT NOT NULL,
    file_hash CHAR(64) NOT NULL,
    format VARCHAR(10) NOT NULL DEFAULT 'HCL'
        CHECK (format IN ('HCL', 'JSON')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(repository_id, file_path, file_hash)
);

-- =========================================================
-- 5. TERRAFORM VARIABLES
-- =========================================================

CREATE TABLE terraform_variables (
    variable_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT NOT NULL REFERENCES projects(project_id),
    variable_name VARCHAR(128) NOT NULL,
    variable_type variable_type NOT NULL,
    variable_value JSONB,
    default_value JSONB,
    sensitive BOOLEAN NOT NULL DEFAULT FALSE,
    required BOOLEAN NOT NULL DEFAULT FALSE,
    description TEXT,

    UNIQUE(project_id, variable_name),

    CHECK (
        NOT required
        OR default_value IS NULL
    )
);

-- Sensitive values should be stored in an external secrets
-- manager. The database stores metadata, not plaintext secrets.
ALTER TABLE terraform_variables
ADD CONSTRAINT sensitive_value_policy
CHECK (
    NOT sensitive
    OR variable_value IS NULL
);

-- =========================================================
-- 6. RESOURCES
-- =========================================================

CREATE TABLE infrastructure_resources (
    resource_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT NOT NULL REFERENCES projects(project_id),
    provider_id BIGINT NOT NULL REFERENCES providers(provider_id),
    resource_type VARCHAR(128) NOT NULL,
    resource_name VARCHAR(128) NOT NULL,
    resource_address VARCHAR(300) NOT NULL,
    attributes JSONB NOT NULL DEFAULT '{}'::JSONB,
    status resource_status NOT NULL DEFAULT 'PLANNED',
    depends_on BIGINT[] NOT NULL DEFAULT '{}',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(project_id, resource_address),

    CHECK (jsonb_typeof(attributes) = 'object')
);

CREATE INDEX idx_resources_project_status
ON infrastructure_resources(project_id, status);

CREATE INDEX idx_resources_attributes
ON infrastructure_resources USING GIN(attributes);

-- =========================================================
-- 7. OUTPUT DEFINITIONS
-- =========================================================

CREATE TABLE terraform_outputs (
    output_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT NOT NULL REFERENCES projects(project_id),
    output_name VARCHAR(128) NOT NULL,
    expression TEXT NOT NULL,
    sensitive BOOLEAN NOT NULL DEFAULT FALSE,
    description TEXT,

    UNIQUE(project_id, output_name)
);

-- =========================================================
-- 8. BRANCHES AND PULL REQUESTS
-- =========================================================

CREATE TABLE branches (
    branch_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id),
    branch_name VARCHAR(120) NOT NULL,
    head_commit VARCHAR(80),
    protected BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(repository_id, branch_name)
);

CREATE TABLE pull_requests (
    pull_request_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id),
    source_branch_id BIGINT NOT NULL REFERENCES branches(branch_id),
    target_branch_id BIGINT NOT NULL REFERENCES branches(branch_id),
    author_id BIGINT NOT NULL REFERENCES users(user_id),
    title VARCHAR(250) NOT NULL,
    status VARCHAR(30) NOT NULL DEFAULT 'OPEN'
        CHECK (status IN (
            'DRAFT',
            'OPEN',
            'CLOSED',
            'MERGED'
        )),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (source_branch_id <> target_branch_id)
);

CREATE INDEX idx_pull_requests_status
ON pull_requests(status, created_at DESC);

-- =========================================================
-- 9. COMMITS
-- =========================================================

CREATE TABLE commits (
    commit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    branch_id BIGINT NOT NULL REFERENCES branches(branch_id),
    commit_hash VARCHAR(80) NOT NULL UNIQUE,
    author_id BIGINT NOT NULL REFERENCES users(user_id),
    message TEXT NOT NULL,
    committed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_commits_branch_time
ON commits(branch_id, committed_at DESC);

-- =========================================================
-- 10. REVIEWS AND APPROVALS
-- =========================================================

CREATE TABLE reviews (
    review_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pull_request_id BIGINT NOT NULL
        REFERENCES pull_requests(pull_request_id),
    reviewer_id BIGINT NOT NULL REFERENCES users(user_id),
    commit_hash VARCHAR(80) NOT NULL,
    decision approval_status NOT NULL DEFAULT 'PENDING',
    submitted_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(pull_request_id, reviewer_id, commit_hash)
);

CREATE TABLE review_comments (
    comment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    review_id BIGINT NOT NULL REFERENCES reviews(review_id),
    file_path TEXT NOT NULL,
    line_number INTEGER CHECK (line_number > 0),
    comment_text TEXT NOT NULL,
    resolved BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- =========================================================
-- 11. BRANCH PROTECTION POLICIES
-- =========================================================

CREATE TABLE branch_protection_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id),
    branch_pattern VARCHAR(120) NOT NULL,
    required_approvals INTEGER NOT NULL DEFAULT 1
        CHECK (required_approvals >= 0),
    require_status_checks BOOLEAN NOT NULL DEFAULT TRUE,
    require_conversations_resolved BOOLEAN NOT NULL DEFAULT TRUE,
    require_linear_history BOOLEAN NOT NULL DEFAULT FALSE,
    allow_direct_push BOOLEAN NOT NULL DEFAULT FALSE,
    allow_force_push BOOLEAN NOT NULL DEFAULT FALSE,
    allow_deletion BOOLEAN NOT NULL DEFAULT FALSE,
    administrator_bypass BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(repository_id, branch_pattern)
);

-- =========================================================
-- 12. REQUIRED STATUS CHECK DEFINITIONS
-- =========================================================

CREATE TABLE required_status_checks (
    check_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    policy_id BIGINT NOT NULL
        REFERENCES branch_protection_policies(policy_id)
        ON DELETE CASCADE,
    check_name VARCHAR(120) NOT NULL,

    UNIQUE(policy_id, check_name)
);

-- =========================================================
-- 13. TERRAFORM EXECUTION RUNS
-- =========================================================

CREATE TABLE terraform_runs (
    run_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT NOT NULL REFERENCES projects(project_id),
    initiated_by BIGINT NOT NULL REFERENCES users(user_id),
    pull_request_id BIGINT REFERENCES pull_requests(pull_request_id),
    action run_action NOT NULL,
    status run_status NOT NULL DEFAULT 'QUEUED',
    terraform_version VARCHAR(30),
    workspace VARCHAR(120) NOT NULL DEFAULT 'default',
    configuration_hash CHAR(64),
    started_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    error_message TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (
        completed_at IS NULL
        OR started_at IS NULL
        OR completed_at >= started_at
    )
);

CREATE INDEX idx_runs_project_created
ON terraform_runs(project_id, created_at DESC);

CREATE INDEX idx_runs_status
ON terraform_runs(status)
WHERE status IN (
    'QUEUED',
    'INITIALIZING',
    'VALIDATING',
    'PLANNING',
    'APPLYING'
);

-- =========================================================
-- 14. EXECUTION PLAN
-- =========================================================

CREATE TABLE terraform_plan_actions (
    plan_action_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_id BIGINT NOT NULL
        REFERENCES terraform_runs(run_id) ON DELETE CASCADE,
    resource_address VARCHAR(300) NOT NULL,
    action plan_action NOT NULL,
    before_attributes JSONB,
    after_attributes JSONB,
    requires_replacement BOOLEAN NOT NULL DEFAULT FALSE,

    UNIQUE(run_id, resource_address)
);

-- =========================================================
-- 15. AUTOMATED STATUS CHECK RESULTS
-- =========================================================

CREATE TABLE status_check_results (
    result_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_id BIGINT NOT NULL REFERENCES terraform_runs(run_id),
    check_name VARCHAR(120) NOT NULL,
    status check_status NOT NULL DEFAULT 'PENDING',
    execution_message TEXT,
    executed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(run_id, check_name)
);

-- =========================================================
-- 16. EXECUTION APPROVALS
-- =========================================================

CREATE TABLE run_approvals (
    approval_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_id BIGINT NOT NULL REFERENCES terraform_runs(run_id),
    approver_id BIGINT NOT NULL REFERENCES users(user_id),
    decision approval_status NOT NULL DEFAULT 'PENDING',
    approved_plan_hash CHAR(64),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(run_id, approver_id)
);

-- =========================================================
-- 17. EXECUTION STATE SNAPSHOTS
-- =========================================================

CREATE TABLE infrastructure_state_snapshots (
    snapshot_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT NOT NULL REFERENCES projects(project_id),
    run_id BIGINT NOT NULL REFERENCES terraform_runs(run_id),
    serial_number BIGINT NOT NULL CHECK (serial_number >= 0),
    state_hash CHAR(64) NOT NULL,
    resource_count INTEGER NOT NULL CHECK (resource_count >= 0),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(project_id, serial_number),
    UNIQUE(run_id)
);

-- Store hashes and metadata only.
-- Native Terraform state should remain in a protected backend.

-- =========================================================
-- 18. AUDIT EVENTS
-- =========================================================

CREATE TABLE audit_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id BIGINT REFERENCES users(user_id),
    run_id BIGINT REFERENCES terraform_runs(run_id),
    event_type VARCHAR(100) NOT NULL,
    details JSONB NOT NULL DEFAULT '{}'::JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_audit_events_time
ON audit_events(created_at DESC);

-- =========================================================
-- 19. RESOURCE TIMESTAMP TRIGGER
-- =========================================================

CREATE OR REPLACE FUNCTION update_resource_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := NOW();
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_resource_timestamp
BEFORE UPDATE ON infrastructure_resources
FOR EACH ROW
EXECUTE FUNCTION update_resource_timestamp();

-- =========================================================
-- 20. EXECUTION STATE VALIDATION
-- =========================================================

CREATE OR REPLACE FUNCTION validate_run_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.status = NEW.status THEN
        RETURN NEW;
    END IF;

    IF OLD.status IN ('SUCCEEDED', 'FAILED', 'CANCELLED') THEN
        RAISE EXCEPTION
            'Terminal run status % cannot be changed',
            OLD.status;
    END IF;

    IF NOT (
        (OLD.status = 'QUEUED'
            AND NEW.status IN ('INITIALIZING', 'CANCELLED'))
        OR
        (OLD.status = 'INITIALIZING'
            AND NEW.status IN ('VALIDATING', 'FAILED', 'CANCELLED'))
        OR
        (OLD.status = 'VALIDATING'
            AND NEW.status IN ('PLANNING', 'FAILED', 'CANCELLED'))
        OR
        (OLD.status = 'PLANNING'
            AND NEW.status IN (
                'AWAITING_APPROVAL',
                'APPLYING',
                'SUCCEEDED',
                'FAILED',
                'CANCELLED'
            ))
        OR
        (OLD.status = 'AWAITING_APPROVAL'
            AND NEW.status IN ('APPLYING', 'FAILED', 'CANCELLED'))
        OR
        (OLD.status = 'APPLYING'
            AND NEW.status IN ('SUCCEEDED', 'FAILED'))
        OR
        (OLD.status = 'DESTROYING'
            AND NEW.status IN ('SUCCEEDED', 'FAILED'))
    ) THEN
        RAISE EXCEPTION
            'Invalid run transition: % -> %',
            OLD.status,
            NEW.status;
    END IF;

    IF NEW.status IN ('SUCCEEDED', 'FAILED', 'CANCELLED') THEN
        NEW.completed_at := NOW();
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_run_transition
BEFORE UPDATE OF status ON terraform_runs
FOR EACH ROW
EXECUTE FUNCTION validate_run_transition();

-- =========================================================
-- 21. APPROVAL POLICY EVALUATION
-- =========================================================

CREATE OR REPLACE FUNCTION evaluate_run_approval(
    p_run_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    v_project_id BIGINT;
    v_environment VARCHAR(30);
    v_required INTEGER;
    v_approved BIGINT;
BEGIN
    SELECT r.project_id, p.environment
    INTO v_project_id, v_environment
    FROM terraform_runs r
    JOIN projects p ON p.project_id = r.project_id
    WHERE r.run_id = p_run_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Run % does not exist', p_run_id;
    END IF;

    SELECT CASE
        WHEN v_environment = 'PRODUCTION' THEN 2
        WHEN v_environment = 'STAGING' THEN 1
        ELSE 0
    END
    INTO v_required;

    SELECT COUNT(DISTINCT a.approver_id)
    INTO v_approved
    FROM run_approvals a
    JOIN users u ON u.user_id = a.approver_id
    WHERE a.run_id = p_run_id
      AND a.decision = 'APPROVED'
      AND u.active = TRUE
      AND u.role IN ('ADMIN', 'REVIEWER');

    RETURN v_approved >= v_required;
END;
$$;

-- =========================================================
-- 22. REQUIRED CHECK EVALUATION
-- =========================================================

CREATE OR REPLACE FUNCTION evaluate_status_checks(
    p_run_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    v_required_count INTEGER;
    v_passed_count INTEGER;
BEGIN
    SELECT COUNT(*)
    INTO v_required_count
    FROM terraform_runs r
    JOIN projects p ON p.project_id = r.project_id
    JOIN repositories repo ON repo.project_id = p.project_id
    JOIN branches b
        ON b.repository_id = repo.repository_id
       AND b.branch_name = repo.default_branch
    JOIN branch_protection_policies bp
        ON bp.repository_id = repo.repository_id
    JOIN required_status_checks rc
        ON rc.policy_id = bp.policy_id
    WHERE r.run_id = p_run_id
      AND bp.branch_pattern = b.branch_name;

    IF v_required_count = 0 THEN
        RETURN TRUE;
    END IF;

    SELECT COUNT(*)
    INTO v_passed_count
    FROM terraform_runs r
    JOIN projects p ON p.project_id = r.project_id
    JOIN repositories repo ON repo.project_id = p.project_id
    JOIN branches b
        ON b.repository_id = repo.repository_id
       AND b.branch_name = repo.default_branch
    JOIN branch_protection_policies bp
        ON bp.repository_id = repo.repository_id
    JOIN required_status_checks rc
        ON rc.policy_id = bp.policy_id
    JOIN status_check_results scr
        ON scr.run_id = r.run_id
       AND scr.check_name = rc.check_name
       AND scr.status = 'PASSED'
    WHERE r.run_id = p_run_id
      AND bp.branch_pattern = b.branch_name;

    RETURN v_passed_count = v_required_count;
END;
$$;

-- =========================================================
-- 23. FINAL INFRASTRUCTURE ELIGIBILITY
-- =========================================================

CREATE OR REPLACE FUNCTION evaluate_merge_eligibility(
    p_run_id BIGINT
)
RETURNS TABLE (
    run_id BIGINT,
    approval_satisfied BOOLEAN,
    checks_satisfied BOOLEAN,
    run_successful BOOLEAN,
    eligible BOOLEAN
)
LANGUAGE sql
AS $$
    SELECT
        r.run_id,
        evaluate_run_approval(r.run_id),
        evaluate_status_checks(r.run_id),
        r.status = 'SUCCEEDED',
        (
            evaluate_run_approval(r.run_id)
            AND evaluate_status_checks(r.run_id)
            AND r.status = 'SUCCEEDED'
        )
    FROM terraform_runs r
    WHERE r.run_id = p_run_id;
$$;

-- =========================================================
-- 24. TRANSACTIONAL INFRASTRUCTURE PLAN PROCESSING
-- =========================================================

CREATE OR REPLACE PROCEDURE process_infrastructure_plan(
    p_run_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_run terraform_runs%ROWTYPE;
BEGIN
    SELECT *
    INTO v_run
    FROM terraform_runs
    WHERE run_id = p_run_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Unknown run ID: %', p_run_id;
    END IF;

    IF v_run.status <> 'PLANNING' THEN
        RAISE EXCEPTION
            'Run must be in PLANNING state';
    END IF;

    IF NOT evaluate_run_approval(p_run_id) THEN
        RAISE EXCEPTION
            'Required execution approvals are missing';
    END IF;

    IF NOT evaluate_status_checks(p_run_id) THEN
        RAISE EXCEPTION
            'Required status checks have not passed';
    END IF;

    UPDATE terraform_runs
    SET status = 'AWAITING_APPROVAL'
    WHERE run_id = p_run_id;

    INSERT INTO audit_events(
        user_id,
        run_id,
        event_type,
        details
    )
    VALUES (
        v_run.initiated_by,
        p_run_id,
        'PLAN_ELIGIBILITY_CONFIRMED',
        jsonb_build_object(
            'action', v_run.action,
            'workspace', v_run.workspace
        )
    );
END;
$$;

-- =========================================================
-- 25. REPORTING VIEWS
-- =========================================================

CREATE OR REPLACE VIEW project_infrastructure_summary AS
SELECT
    p.project_id,
    p.project_name,
    p.environment,
    COUNT(DISTINCT ir.resource_id) AS resource_count,
    COUNT(DISTINCT tr.run_id) AS execution_count,
    COUNT(DISTINCT tr.run_id)
        FILTER (WHERE tr.status = 'SUCCEEDED')
        AS successful_runs,
    COUNT(DISTINCT tr.run_id)
        FILTER (WHERE tr.status = 'FAILED')
        AS failed_runs
FROM projects p
LEFT JOIN infrastructure_resources ir
    ON ir.project_id = p.project_id
LEFT JOIN terraform_runs tr
    ON tr.project_id = p.project_id
GROUP BY
    p.project_id,
    p.project_name,
    p.environment;

CREATE OR REPLACE VIEW active_execution_runs AS
SELECT
    run_id,
    project_id,
    action,
    workspace,
    status,
    created_at
FROM terraform_runs
WHERE status IN (
    'QUEUED',
    'INITIALIZING',
    'VALIDATING',
    'PLANNING',
    'AWAITING_APPROVAL',
    'APPLYING',
    'DESTROYING'
);

-- =========================================================
-- 26. SAMPLE USERS AND PROJECTS
-- =========================================================

INSERT INTO users(username, email, role)
VALUES
    ('infrastructure_admin', 'admin@example.org', 'ADMIN'),
    ('cloud_engineer', 'engineer@example.org', 'ENGINEER'),
    ('security_reviewer', 'security@example.org', 'REVIEWER'),
    ('platform_reviewer', 'platform@example.org', 'REVIEWER'),
    ('auditor', 'auditor@example.org', 'AUDITOR');

INSERT INTO projects(
    project_name,
    environment,
    owner_id
)
SELECT
    'cloud-platform',
    'PRODUCTION',
    user_id
FROM users
WHERE username = 'infrastructure_admin';

INSERT INTO repositories(
    project_id,
    repository_name,
    default_branch,
    remote_url
)
SELECT
    project_id,
    'cloud-infrastructure',
    'main',
    'https://github.com/example/cloud-infrastructure'
FROM projects
WHERE project_name = 'cloud-platform';

-- =========================================================
-- 27. PROVIDER AND RESOURCE CONFIGURATION
-- =========================================================

INSERT INTO providers(
    provider_name,
    provider_version,
    source_address
)
VALUES
    ('aws', '5.82.0', 'hashicorp/aws'),
    ('random', '3.6.3', 'hashicorp/random');

INSERT INTO terraform_variables(
    project_id,
    variable_name,
    variable_type,
    variable_value,
    required,
    description
)
SELECT
    project_id,
    'region',
    'STRING',
    '"ap-south-1"'::JSONB,
    TRUE,
    'Cloud deployment region'
FROM projects
WHERE project_name = 'cloud-platform';

INSERT INTO terraform_variables(
    project_id,
    variable_name,
    variable_type,
    variable_value,
    required,
    description
)
SELECT
    project_id,
    'instance_count',
    'NUMBER',
    '2'::JSONB,
    FALSE,
    'Number of application instances'
FROM projects
WHERE project_name = 'cloud-platform';

INSERT INTO terraform_variables(
    project_id,
    variable_name,
    variable_type,
    sensitive,
    required,
    description
)
SELECT
    project_id,
    'database_password',
    'STRING',
    TRUE,
    TRUE,
    'External secret reference required'
FROM projects
WHERE project_name = 'cloud-platform';

INSERT INTO infrastructure_resources(
    project_id,
    provider_id,
    resource_type,
    resource_name,
    resource_address,
    attributes,
    status
)
SELECT
    p.project_id,
    pr.provider_id,
    'aws_instance',
    'application',
    'aws_instance.application',
    jsonb_build_object(
        'ami', 'ami-0123456789abcdef0',
        'instance_type', 't3.micro',
        'region', 'ap-south-1'
    ),
    'CREATED'
FROM projects p
JOIN providers pr
    ON pr.provider_name = 'aws'
WHERE p.project_name = 'cloud-platform';

INSERT INTO terraform_outputs(
    project_id,
    output_name,
    expression,
    sensitive,
    description
)
SELECT
    project_id,
    'application_instance_id',
    'aws_instance.application.id',
    FALSE,
    'Application instance identifier'
FROM projects
WHERE project_name = 'cloud-platform';

-- =========================================================
-- 28. BRANCH PROTECTION AND STATUS CHECKS
-- =========================================================

INSERT INTO branches(
    repository_id,
    branch_name,
    protected
)
SELECT
    repository_id,
    'main',
    TRUE
FROM repositories
WHERE repository_name = 'cloud-infrastructure';

INSERT INTO branches(
    repository_id,
    branch_name,
    protected
)
SELECT
    repository_id,
    'feature/terraform-foundations',
    FALSE
FROM repositories
WHERE repository_name = 'cloud-infrastructure';

INSERT INTO branch_protection_policies(
    repository_id,
    branch_pattern,
    required_approvals,
    require_status_checks,
    require_conversations_resolved,
    require_linear_history,
    allow_direct_push,
    allow_force_push,
    allow_deletion,
    administrator_bypass
)
SELECT
    repository_id,
    'main',
    2,
    TRUE,
    TRUE,
    TRUE,
    FALSE,
    FALSE,
    FALSE,
    FALSE
FROM repositories
WHERE repository_name = 'cloud-infrastructure';

INSERT INTO required_status_checks(
    policy_id,
    check_name
)
SELECT
    policy_id,
    check_name
FROM branch_protection_policies bp
CROSS JOIN (
    VALUES
        ('terraform_validate'),
        ('security_scan')
) AS checks(check_name)
WHERE bp.branch_pattern = 'main';

-- =========================================================
-- 29. SAMPLE PULL REQUEST
-- =========================================================

INSERT INTO pull_requests(
    repository_id,
    source_branch_id,
    target_branch_id,
    author_id,
    title,
    status
)
SELECT
    repo.repository_id,
    source.branch_id,
    target.branch_id,
    author.user_id,
    'Add cloud infrastructure configuration',
    'OPEN'
FROM repositories repo
JOIN branches source
    ON source.repository_id = repo.repository_id
   AND source.branch_name = 'feature/terraform-foundations'
JOIN branches target
    ON target.repository_id = repo.repository_id
   AND target.branch_name = 'main'
JOIN users author
    ON author.username = 'cloud_engineer'
WHERE repo.repository_name = 'cloud-infrastructure';

-- =========================================================
-- 30. SAMPLE REVIEWS
-- =========================================================

INSERT INTO reviews(
    pull_request_id,
    reviewer_id,
    commit_hash,
    decision
)
SELECT
    pr.pull_request_id,
    u.user_id,
    'commit-infrastructure-001',
    'APPROVED'
FROM pull_requests pr
JOIN users u
    ON u.username IN (
        'security_reviewer',
        'platform_reviewer'
    )
WHERE pr.title = 'Add cloud infrastructure configuration';

INSERT INTO review_comments(
    review_id,
    file_path,
    line_number,
    comment_text,
    resolved
)
SELECT
    r.review_id,
    'main.tf',
    12,
    'Verify that the instance configuration uses the approved size.',
    TRUE
FROM reviews r
LIMIT 1;

-- =========================================================
-- 31. EXECUTION RUNS
-- =========================================================

INSERT INTO terraform_runs(
    project_id,
    initiated_by,
    pull_request_id,
    action,
    status,
    terraform_version,
    workspace,
    configuration_hash,
    started_at
)
SELECT
    p.project_id,
    u.user_id,
    pr.pull_request_id,
    'APPLY',
    'PLANNING',
    '1.11.4',
    'production',
    repeat('a', 64),
    NOW()
FROM projects p
JOIN users u
    ON u.username = 'cloud_engineer'
JOIN pull_requests pr
    ON pr.title = 'Add cloud infrastructure configuration'
WHERE p.project_name = 'cloud-platform';

-- A second run represents a failed validation scenario.
INSERT INTO terraform_runs(
    project_id,
    initiated_by,
    action,
    status,
    terraform_version,
    workspace,
    configuration_hash,
    started_at
)
SELECT
    p.project_id,
    u.user_id,
    'PLAN',
    'FAILED',
    '1.11.4',
    'development',
    repeat('b', 64),
    NOW()
FROM projects p
JOIN users u
    ON u.username = 'cloud_engineer'
WHERE p.project_name = 'cloud-platform';

-- =========================================================
-- 32. SAMPLE APPROVALS AND CHECK RESULTS
-- =========================================================

INSERT INTO run_approvals(
    run_id,
    approver_id,
    decision,
    approved_plan_hash
)
SELECT
    r.run_id,
    u.user_id,
    'APPROVED',
    repeat('c', 64)
FROM terraform_runs r
JOIN users u
    ON u.username IN (
        'security_reviewer',
        'platform_reviewer'
    )
WHERE r.workspace = 'production';

INSERT INTO status_check_results(
    run_id,
    check_name,
    status,
    execution_message
)
SELECT
    r.run_id,
    checks.check_name,
    checks.status,
    checks.message
FROM terraform_runs r
CROSS JOIN (
    VALUES
        (
            'terraform_validate',
            'PASSED'::check_status,
            'Configuration validation successful'
        ),
        (
            'security_scan',
            'PASSED'::check_status,
            'Security checks successful'
        )
) AS checks(check_name, status, message)
WHERE r.workspace = 'production';

-- =========================================================
-- 33. SAMPLE PLAN ACTIONS
-- =========================================================

INSERT INTO terraform_plan_actions(
    run_id,
    resource_address,
    action,
    after_attributes
)
SELECT
    r.run_id,
    'aws_instance.application',
    'UPDATE',
    jsonb_build_object(
        'instance_type', 't3.small',
        'region', 'ap-south-1'
    )
FROM terraform_runs r
WHERE r.workspace = 'production';

-- =========================================================
-- 34. TRANSACTIONAL RUN PROCESSING
-- =========================================================

COMMIT;

-- The procedure executes in a separate transaction.
CALL process_infrastructure_plan(
    (
        SELECT run_id
        FROM terraform_runs
        WHERE workspace = 'production'
        LIMIT 1
    )
);

-- =========================================================
-- 35. RETRIEVAL QUERIES
-- =========================================================

SELECT
    p.project_name,
    p.environment,
    pr.provider_name,
    pr.provider_version
FROM projects p
JOIN providers pr ON pr.status = 'ACTIVE';

SELECT
    resource_address,
    resource_type,
    status,
    attributes
FROM infrastructure_resources
ORDER BY resource_address;

SELECT
    variable_name,
    variable_type,
    sensitive,
    CASE
        WHEN sensitive THEN '[REDACTED]'
        ELSE COALESCE(variable_value::TEXT, '[UNSET]')
    END AS displayed_value
FROM terraform_variables;

-- =========================================================
-- 36. VALIDATION QUERIES
-- =========================================================

-- Identify required variables that have no configured value
-- and no default value.
SELECT
    variable_name,
    variable_type
FROM terraform_variables
WHERE required = TRUE
  AND variable_value IS NULL
  AND default_value IS NULL;

-- Identify resource definitions using disabled providers.
SELECT
    ir.resource_address,
    pr.provider_name,
    pr.status
FROM infrastructure_resources ir
JOIN providers pr USING (provider_id)
WHERE pr.status <> 'ACTIVE';

-- =========================================================
-- 37. PLAN AGGREGATION
-- =========================================================

SELECT
    r.run_id,
    r.workspace,
    pa.action,
    COUNT(*) AS resource_count
FROM terraform_runs r
JOIN terraform_plan_actions pa USING (run_id)
GROUP BY
    r.run_id,
    r.workspace,
    pa.action
ORDER BY r.run_id, pa.action;

-- =========================================================
-- 38. STATUS CHECK REPORT
-- =========================================================

SELECT
    r.run_id,
    scr.check_name,
    scr.status,
    scr.execution_message
FROM terraform_runs r
JOIN status_check_results scr USING (run_id)
ORDER BY r.run_id, scr.check_name;

-- =========================================================
-- 39. APPROVAL REPORT
-- =========================================================

SELECT
    r.run_id,
    u.username,
    u.role,
    a.decision,
    a.approved_plan_hash
FROM run_approvals a
JOIN terraform_runs r USING (run_id)
JOIN users u ON u.user_id = a.approver_id
ORDER BY r.run_id, u.username;

-- =========================================================
-- 40. MERGE AND EXECUTION ELIGIBILITY
-- =========================================================

SELECT *
FROM evaluate_merge_eligibility(
    (
        SELECT run_id
        FROM terraform_runs
        WHERE workspace = 'production'
        LIMIT 1
    )
);

-- =========================================================
-- 41. PROJECT REPORT
-- =========================================================

SELECT *
FROM project_infrastructure_summary
ORDER BY project_name;

-- =========================================================
-- 42. EXECUTION MONITORING
-- =========================================================

SELECT *
FROM active_execution_runs
ORDER BY created_at DESC;

-- =========================================================
-- 43. RESOURCE DEPENDENCY ANALYSIS
-- =========================================================

WITH RECURSIVE resource_dependencies AS (
    SELECT
        resource_id,
        resource_address,
        depends_on,
        0 AS dependency_level
    FROM infrastructure_resources

    UNION ALL

    SELECT
        dependency.resource_id,
        dependency.resource_address,
        dependency.depends_on,
        parent.dependency_level + 1
    FROM resource_dependencies parent
    JOIN infrastructure_resources dependency
        ON dependency.resource_id = ANY(parent.depends_on)
    WHERE parent.dependency_level < 20
)
SELECT DISTINCT
    resource_address,
    dependency_level
FROM resource_dependencies
ORDER BY dependency_level, resource_address;

-- =========================================================
-- 44. AUDIT REPORT
-- =========================================================

SELECT
    event_id,
    event_type,
    user_id,
    run_id,
    details,
    created_at
FROM audit_events
ORDER BY created_at DESC;

-- =========================================================
-- 45. STATE SNAPSHOT REPORT
-- =========================================================

SELECT
    project_id,
    run_id,
    serial_number,
    state_hash,
    resource_count,
    created_at
FROM infrastructure_state_snapshots
ORDER BY project_id, serial_number DESC;

-- =========================================================
-- 46. OPERATIONAL NOTES
-- =========================================================

/*
 * Terraform workflow:
 *
 * 1. terraform init
 * 2. terraform validate
 * 3. terraform plan
 * 4. Review plan and obtain approvals
 * 5. terraform apply
 * 6. terraform output
 * 7. terraform destroy when required
 *
 * Provider:
 *   Supplies resource-specific API integrations.
 *
 * Resource:
 *   Represents managed infrastructure.
 *
 * Variable:
 *   Supplies reusable configuration input.
 *
 * Output:
 *   Exposes selected values from infrastructure state.
 *
 * Execution run:
 *   Records an infrastructure operation.
 *
 * Plan:
 *   Describes intended infrastructure changes.
 *
 * State:
 *   Records Terraform's mapping between configuration
 *   and managed real-world objects.
 *
 * Security:
 *   Native state files may contain secrets.
 *   Use encrypted remote state, access control,
 *   state locking, and external secret management.
 *
 * The database records execution metadata and does not
 * implement Terraform's native state reconciliation engine.
 */
