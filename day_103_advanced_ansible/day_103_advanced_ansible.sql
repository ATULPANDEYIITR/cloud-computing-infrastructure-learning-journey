/*
===============================================================================
REUSABLE AUTOMATION MANAGEMENT SYSTEM
PostgreSQL 14+

Features:
1. Role-based access control.
2. Reusable automation templates.
3. Registered automation handlers.
4. Environment/session-based secret references.
5. Execution auditing.
6. Template management.
7. Transaction-safe execution.

Secrets are never stored in database tables.
===============================================================================
*/

BEGIN;

CREATE SCHEMA IF NOT EXISTS automation;

SET search_path TO automation, public;

-- ============================================================================
-- 1. ROLES
-- ============================================================================

CREATE TABLE IF NOT EXISTS roles (
    role_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    role_name VARCHAR(64) NOT NULL UNIQUE,
    description VARCHAR(500),
    active BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT valid_role_name CHECK (
        role_name ~ '^[a-zA-Z0-9_-]{1,64}$'
    )
);

CREATE TABLE IF NOT EXISTS permissions (
    permission_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    permission_code VARCHAR(100) NOT NULL UNIQUE,

    CONSTRAINT valid_permission CHECK (
        permission_code ~ '^[a-zA-Z0-9_:*.-]{1,100}$'
    )
);

CREATE TABLE IF NOT EXISTS role_permissions (
    role_id BIGINT NOT NULL REFERENCES roles(role_id)
        ON DELETE CASCADE,
    permission_id BIGINT NOT NULL REFERENCES permissions(permission_id)
        ON DELETE CASCADE,

    PRIMARY KEY (role_id, permission_id)
);

-- Map authenticated PostgreSQL login identities to application roles.
CREATE TABLE IF NOT EXISTS principals (
    principal_name VARCHAR(128) PRIMARY KEY,
    role_id BIGINT NOT NULL REFERENCES roles(role_id),
    active BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT valid_principal CHECK (
        length(principal_name) BETWEEN 1 AND 128
    )
);

-- ============================================================================
-- 2. REGISTERED HANDLERS
-- ============================================================================

CREATE TABLE IF NOT EXISTS handlers (
    handler_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    handler_name VARCHAR(64) NOT NULL UNIQUE,
    description VARCHAR(500),
    requires_secret BOOLEAN NOT NULL DEFAULT FALSE,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT valid_handler_name CHECK (
        handler_name ~ '^[a-zA-Z0-9_-]{1,64}$'
    )
);

-- ============================================================================
-- 3. REUSABLE AUTOMATION TEMPLATES
-- ============================================================================

CREATE TABLE IF NOT EXISTS templates (
    template_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    template_name VARCHAR(64) NOT NULL UNIQUE,
    handler_id BIGINT NOT NULL REFERENCES handlers(handler_id),
    required_permission VARCHAR(100) NOT NULL
        REFERENCES permissions(permission_code),
    message_template VARCHAR(2000) NOT NULL,
    secret_reference VARCHAR(64),
    enabled BOOLEAN NOT NULL DEFAULT TRUE,
    created_by VARCHAR(128) NOT NULL DEFAULT session_user,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_template_name CHECK (
        template_name ~ '^[a-zA-Z0-9_-]{1,64}$'
    ),

    CONSTRAINT valid_secret_reference CHECK (
        secret_reference IS NULL
        OR secret_reference ~ '^[a-zA-Z0-9_-]{1,64}$'
    ),

    CONSTRAINT valid_template_message CHECK (
        length(message_template) BETWEEN 1 AND 2000
    )
);

CREATE INDEX IF NOT EXISTS idx_templates_handler
    ON templates(handler_id);

CREATE INDEX IF NOT EXISTS idx_templates_enabled
    ON templates(enabled);

-- ============================================================================
-- 4. EXECUTION AUDIT
-- ============================================================================

CREATE TABLE IF NOT EXISTS execution_audit (
    execution_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    template_id BIGINT REFERENCES templates(template_id)
        ON DELETE SET NULL,
    template_name VARCHAR(64) NOT NULL,
    principal_name VARCHAR(128) NOT NULL,
    role_name VARCHAR(64),
    handler_name VARCHAR(64),
    execution_status VARCHAR(20) NOT NULL,
    error_message VARCHAR(500),
    executed_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_execution_status CHECK (
        execution_status IN ('success', 'failed', 'denied')
    )
);

CREATE INDEX IF NOT EXISTS idx_execution_audit_time
    ON execution_audit(executed_at DESC);

CREATE INDEX IF NOT EXISTS idx_execution_audit_template
    ON execution_audit(template_name);

CREATE INDEX IF NOT EXISTS idx_execution_audit_status
    ON execution_audit(execution_status);

-- ============================================================================
-- 5. SEED APPLICATION ROLES AND PERMISSIONS
-- ============================================================================

INSERT INTO roles (role_name, description)
VALUES
    ('admin', 'Automation administrator'),
    ('operator', 'Notification automation operator'),
    ('analyst', 'Reporting automation analyst')
ON CONFLICT (role_name) DO NOTHING;

INSERT INTO permissions (permission_code)
VALUES
    ('run:notify'),
    ('run:report'),
    ('manage:templates')
ON CONFLICT (permission_code) DO NOTHING;

INSERT INTO role_permissions (role_id, permission_id)
SELECT r.role_id, p.permission_id
FROM roles r
CROSS JOIN permissions p
WHERE
    (r.role_name = 'admin'
        AND p.permission_code IN (
            'run:notify',
            'run:report',
            'manage:templates'
        ))
    OR
    (r.role_name = 'operator'
        AND p.permission_code = 'run:notify')
    OR
    (r.role_name = 'analyst'
        AND p.permission_code = 'run:report')
ON CONFLICT DO NOTHING;

-- Register trusted built-in handlers.
INSERT INTO handlers (
    handler_name,
    description,
    requires_secret
)
VALUES
    ('notify', 'Authenticated notification simulation', TRUE),
    ('report', 'Report generation handler', FALSE)
ON CONFLICT (handler_name) DO NOTHING;

-- ============================================================================
-- 6. SEED REUSABLE TEMPLATES
-- ============================================================================

INSERT INTO templates (
    template_name,
    handler_id,
    required_permission,
    message_template,
    secret_reference
)
SELECT
    'welcome',
    h.handler_id,
    'run:notify',
    'Welcome, {{name}}. Your automation request was processed.',
    'AUTOMATION_SECRET_NOTIFY'
FROM handlers h
WHERE h.handler_name = 'notify'
ON CONFLICT (template_name) DO NOTHING;

INSERT INTO templates (
    template_name,
    handler_id,
    required_permission,
    message_template,
    secret_reference
)
SELECT
    'daily-report',
    h.handler_id,
    'run:report',
    'Daily automation report for {{name}}.',
    NULL
FROM handlers h
WHERE h.handler_name = 'report'
ON CONFLICT (template_name) DO NOTHING;

-- Map the current database login to the administrator role.
INSERT INTO principals (principal_name, role_id)
SELECT session_user, role_id
FROM roles
WHERE role_name = 'admin'
ON CONFLICT (principal_name) DO NOTHING;

-- ============================================================================
-- 7. PERMISSION VALIDATION FUNCTION
-- ============================================================================

CREATE OR REPLACE FUNCTION has_permission(
    p_principal VARCHAR,
    p_permission VARCHAR
)
RETURNS BOOLEAN
LANGUAGE SQL
STABLE
SECURITY INVOKER
SET search_path = automation, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM principals pr
        JOIN roles r
            ON r.role_id = pr.role_id
        JOIN role_permissions rp
            ON rp.role_id = r.role_id
        JOIN permissions p
            ON p.permission_id = rp.permission_id
        WHERE pr.principal_name = p_principal
          AND pr.active = TRUE
          AND r.active = TRUE
          AND p.permission_code = p_permission
    );
$$;

-- ============================================================================
-- 8. TEMPLATE REGISTRATION FUNCTION
-- ============================================================================

CREATE OR REPLACE FUNCTION register_template(
    p_template_name VARCHAR,
    p_handler_name VARCHAR,
    p_permission VARCHAR,
    p_message VARCHAR,
    p_secret_reference VARCHAR DEFAULT NULL
)
RETURNS BIGINT
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = automation, pg_temp
AS $$
DECLARE
    v_handler_id BIGINT;
    v_template_id BIGINT;
    v_requires_secret BOOLEAN;
BEGIN
    IF NOT has_permission(session_user, 'manage:templates') THEN
        RAISE EXCEPTION 'Template management permission denied.';
    END IF;

    IF p_template_name IS NULL
       OR p_template_name !~ '^[a-zA-Z0-9_-]{1,64}$' THEN
        RAISE EXCEPTION 'Invalid template name.';
    END IF;

    IF p_handler_name IS NULL
       OR p_handler_name !~ '^[a-zA-Z0-9_-]{1,64}$' THEN
        RAISE EXCEPTION 'Invalid handler name.';
    END IF;

    IF p_message IS NULL
       OR length(p_message) NOT BETWEEN 1 AND 2000 THEN
        RAISE EXCEPTION 'Invalid template message.';
    END IF;

    IF p_secret_reference IS NOT NULL
       AND p_secret_reference !~ '^[a-zA-Z0-9_-]{1,64}$' THEN
        RAISE EXCEPTION 'Invalid secret reference.';
    END IF;

    SELECT handler_id, requires_secret
    INTO v_handler_id, v_requires_secret
    FROM handlers
    WHERE handler_name = p_handler_name
      AND enabled = TRUE;

    IF v_handler_id IS NULL THEN
        RAISE EXCEPTION 'Handler unavailable.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM permissions
        WHERE permission_code = p_permission
    ) THEN
        RAISE EXCEPTION 'Unknown required permission.';
    END IF;

    IF v_requires_secret AND p_secret_reference IS NULL THEN
        RAISE EXCEPTION 'Handler requires a secret reference.';
    END IF;

    INSERT INTO templates (
        template_name,
        handler_id,
        required_permission,
        message_template,
        secret_reference,
        created_by
    )
    VALUES (
        p_template_name,
        v_handler_id,
        p_permission,
        p_message,
        p_secret_reference,
        session_user
    )
    RETURNING template_id INTO v_template_id;

    RETURN v_template_id;
END;
$$;

-- ============================================================================
-- 9. TEMPLATE RENDERING FUNCTION
-- ============================================================================

CREATE OR REPLACE FUNCTION render_template(
    p_template VARCHAR,
    p_name VARCHAR
)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
SET search_path = automation, pg_temp
AS $$
BEGIN
    IF p_template IS NULL
       OR p_name IS NULL
       OR length(p_name) NOT BETWEEN 1 AND 500
       OR p_name ~ '[[:cntrl:]]' THEN
        RAISE EXCEPTION 'Invalid template input.';
    END IF;

    IF p_template NOT LIKE '%{{name}}%' THEN
        RAISE EXCEPTION 'Required template variable is missing.';
    END IF;

    RETURN replace(p_template, '{{name}}', p_name);
END;
$$;

-- ============================================================================
-- 10. AUTOMATION EXECUTION FUNCTION
-- ============================================================================

CREATE OR REPLACE FUNCTION run_automation(
    p_template_name VARCHAR,
    p_name VARCHAR
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = automation, pg_temp
AS $$
DECLARE
    v_template templates%ROWTYPE;
    v_handler handlers%ROWTYPE;
    v_role VARCHAR(64);
    v_secret TEXT;
    v_message TEXT;
    v_execution_id UUID := gen_random_uuid();
    v_timestamp TIMESTAMPTZ := CURRENT_TIMESTAMP;
    v_output JSONB;
BEGIN
    IF p_template_name IS NULL
       OR p_template_name !~ '^[a-zA-Z0-9_-]{1,64}$' THEN
        RAISE EXCEPTION 'Invalid template identifier.';
    END IF;

    IF p_name IS NULL
       OR length(p_name) NOT BETWEEN 1 AND 500
       OR p_name ~ '[[:cntrl:]]' THEN
        RAISE EXCEPTION 'Invalid name.';
    END IF;

    SELECT *
    INTO v_template
    FROM templates
    WHERE template_name = p_template_name
      AND enabled = TRUE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Template unavailable.';
    END IF;

    IF NOT has_permission(
        session_user,
        v_template.required_permission
    ) THEN
        INSERT INTO execution_audit (
            execution_id,
            template_id,
            template_name,
            principal_name,
            execution_status,
            error_message
        )
        VALUES (
            v_execution_id,
            v_template.template_id,
            p_template_name,
            session_user,
            'denied',
            'Required permission unavailable.'
        );

        RAISE EXCEPTION 'Execution permission denied.';
    END IF;

    SELECT *
    INTO v_handler
    FROM handlers
    WHERE handler_id = v_template.handler_id
      AND enabled = TRUE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Handler unavailable.';
    END IF;

    v_message := render_template(
        v_template.message_template,
        p_name
    );

    IF v_handler.requires_secret THEN
        IF v_template.secret_reference IS NULL THEN
            RAISE EXCEPTION 'Required secret reference missing.';
        END IF;

        /*
         * Secrets must be supplied through a trusted database session.
         * Do not store actual credentials in templates or tables.
         */
        v_secret := current_setting(
            'app.' || v_template.secret_reference,
            TRUE
        );

        IF v_secret IS NULL OR length(v_secret) = 0 THEN
            RAISE EXCEPTION 'Required secret unavailable.';
        END IF;

        v_output := jsonb_build_object(
            'handler', 'notify',
            'delivery', 'simulated',
            'authenticated', TRUE,
            'message', v_message
        );

        v_secret := NULL;

    ELSE
        IF v_handler.handler_name <> 'report' THEN
            RAISE EXCEPTION 'Unsupported built-in handler.';
        END IF;

        v_output := jsonb_build_object(
            'handler', 'report',
            'status', 'generated',
            'message', v_message,
            'generated_at', v_timestamp
        );
    END IF;

    SELECT r.role_name
    INTO v_role
    FROM principals pr
    JOIN roles r ON r.role_id = pr.role_id
    WHERE pr.principal_name = session_user;

    INSERT INTO execution_audit (
        execution_id,
        template_id,
        template_name,
        principal_name,
        role_name,
        handler_name,
        execution_status
    )
    VALUES (
        v_execution_id,
        v_template.template_id,
        p_template_name,
        session_user,
        v_role,
        v_handler.handler_name,
        'success'
    );

    RETURN jsonb_build_object(
        'execution_id', v_execution_id,
        'template', p_template_name,
        'handler', v_handler.handler_name,
        'status', 'success',
        'output', v_output,
        'timestamp', v_timestamp
    );

EXCEPTION
    WHEN OTHERS THEN
        /*
         * The failed execution and its audit entry must be committed
         * together by the caller if failure auditing is required.
         * PostgreSQL rolls back this function's statement on exception.
         */
        RAISE;
END;
$$;

-- ============================================================================
-- 11. TEMPLATE LISTING VIEW
-- ============================================================================

CREATE OR REPLACE VIEW available_templates AS
SELECT
    t.template_id,
    t.template_name,
    h.handler_name,
    t.required_permission,
    t.enabled,
    t.created_at,
    t.updated_at
FROM templates t
JOIN handlers h
    ON h.handler_id = t.handler_id;

COMMIT;

-- ============================================================================
-- 12. EXECUTION EXAMPLES
-- ============================================================================

-- List available templates:
-- SELECT * FROM automation.available_templates;

-- List roles and their permissions:
-- SELECT r.role_name, p.permission_code
-- FROM automation.roles r
-- JOIN automation.role_permissions rp USING (role_id)
-- JOIN automation.permissions p USING (permission_id);

-- Execute report automation:
-- SELECT automation.run_automation('daily-report', 'Operations');

-- Execute notification automation:
-- First set a trusted session-level secret:
-- SET app.AUTOMATION_SECRET_NOTIFY = 'example-session-secret';
-- SELECT automation.run_automation('welcome', 'Operations');

-- View execution history:
-- SELECT *
-- FROM automation.execution_audit
-- ORDER BY executed_at DESC;

-- Register another template as an authorized administrator:
-- SELECT automation.register_template(
--     'weekly-report',
--     'report',
--     'run:report',
--     'Weekly automation report for {{name}}.',
--     NULL
-- );
