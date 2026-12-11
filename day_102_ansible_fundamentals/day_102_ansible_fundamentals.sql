/*
 * ANSIBLE FUNDAMENTALS
 *
 * PostgreSQL 15+
 *
 * Relational automation model:
 * Organizations
 *   -> Environments
 *   -> Inventories
 *   -> Inventory Groups
 *   -> Hosts
 *   -> Host Variables / Group Variables
 *   -> Playbooks
 *   -> Plays
 *   -> Tasks
 *   -> Modules
 *   -> Execution Runs
 *   -> Task Results
 *   -> Handlers
 *
 * The database models automation configuration and execution records.
 * It does not execute SSH commands or replace the Ansible runtime.
 *
 * Execute:
 * psql -U postgres -d postgres -f ansible_fundamentals.sql
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS ansible_lab;

SET search_path TO ansible_lab, public;

-- ---------------------------------------------------------
-- 1. ENUM TYPES
-- ---------------------------------------------------------

CREATE TYPE environment_type AS ENUM (
    'development',
    'testing',
    'staging',
    'production'
);

CREATE TYPE host_status AS ENUM (
    'active',
    'maintenance',
    'disabled'
);

CREATE TYPE module_type AS ENUM (
    'package',
    'service',
    'file',
    'copy',
    'template',
    'debug',
    'command',
    'shell'
);

CREATE TYPE task_status AS ENUM (
    'pending',
    'running',
    'changed',
    'ok',
    'skipped',
    'failed'
);

CREATE TYPE execution_status AS ENUM (
    'pending',
    'running',
    'successful',
    'failed',
    'cancelled'
);

CREATE TYPE variable_scope AS ENUM (
    'global',
    'inventory',
    'group',
    'host',
    'play',
    'task',
    'extra'
);

-- ---------------------------------------------------------
-- 2. ORGANIZATIONS AND ENVIRONMENTS
-- ---------------------------------------------------------

CREATE TABLE organizations (
    organization_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    organization_name VARCHAR(150) NOT NULL UNIQUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE environments (
    environment_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    organization_id BIGINT NOT NULL
        REFERENCES organizations(organization_id)
        ON DELETE CASCADE,

    environment_name VARCHAR(100) NOT NULL,

    environment_type environment_type NOT NULL,

    description TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (organization_id, environment_name)
);

-- ---------------------------------------------------------
-- 3. INVENTORIES
-- ---------------------------------------------------------

CREATE TABLE inventories (
    inventory_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    environment_id BIGINT NOT NULL
        REFERENCES environments(environment_id)
        ON DELETE CASCADE,

    inventory_name VARCHAR(150) NOT NULL,

    description TEXT,

    is_active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (environment_id, inventory_name)
);

CREATE TABLE inventory_groups (
    group_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    inventory_id BIGINT NOT NULL
        REFERENCES inventories(inventory_id)
        ON DELETE CASCADE,

    group_name VARCHAR(100) NOT NULL,

    description TEXT,

    UNIQUE (inventory_id, group_name),

    UNIQUE (group_id, inventory_id)
);

-- ---------------------------------------------------------
-- 4. HOSTS
-- ---------------------------------------------------------

CREATE TABLE hosts (
    host_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    inventory_id BIGINT NOT NULL
        REFERENCES inventories(inventory_id)
        ON DELETE CASCADE,

    hostname VARCHAR(150) NOT NULL,

    ansible_host INET NOT NULL,

    ssh_user VARCHAR(100) NOT NULL,

    ssh_port INTEGER NOT NULL DEFAULT 22,

    status host_status NOT NULL DEFAULT 'active',

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (inventory_id, hostname),

    UNIQUE (host_id, inventory_id),

    CHECK (ssh_port BETWEEN 1 AND 65535),

    CHECK (hostname <> ''),

    CHECK (ssh_user <> '')
);

CREATE TABLE group_memberships (
    group_id BIGINT NOT NULL,

    host_id BIGINT NOT NULL,

    inventory_id BIGINT NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    PRIMARY KEY (group_id, host_id),

    FOREIGN KEY (group_id, inventory_id)
        REFERENCES inventory_groups(group_id, inventory_id)
        ON DELETE CASCADE,

    FOREIGN KEY (host_id, inventory_id)
        REFERENCES hosts(host_id, inventory_id)
        ON DELETE CASCADE
);

CREATE INDEX idx_hosts_inventory_status
    ON hosts(inventory_id, status);

CREATE INDEX idx_hosts_address
    ON hosts(ansible_host);

CREATE INDEX idx_group_memberships_host
    ON group_memberships(host_id);

-- ---------------------------------------------------------
-- 5. VARIABLES
-- ---------------------------------------------------------

CREATE TABLE automation_variables (
    variable_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    inventory_id BIGINT NOT NULL
        REFERENCES inventories(inventory_id)
        ON DELETE CASCADE,

    scope variable_scope NOT NULL,

    group_id BIGINT,

    host_id BIGINT,

    variable_name VARCHAR(150) NOT NULL,

    variable_value JSONB NOT NULL,

    is_sensitive BOOLEAN NOT NULL DEFAULT FALSE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CHECK (variable_name ~ '^[a-zA-Z_][a-zA-Z0-9_]*$'),

    CHECK (
        (scope = 'group' AND group_id IS NOT NULL AND host_id IS NULL)
        OR
        (scope = 'host' AND host_id IS NOT NULL AND group_id IS NULL)
        OR
        (
            scope NOT IN ('group', 'host')
            AND group_id IS NULL
            AND host_id IS NULL
        )
    ),

    FOREIGN KEY (group_id, inventory_id)
        REFERENCES inventory_groups(group_id, inventory_id)
        ON DELETE CASCADE,

    FOREIGN KEY (host_id, inventory_id)
        REFERENCES hosts(host_id, inventory_id)
        ON DELETE CASCADE
);

CREATE UNIQUE INDEX uq_group_variable
    ON automation_variables(group_id, variable_name)
    WHERE scope = 'group';

CREATE UNIQUE INDEX uq_host_variable
    ON automation_variables(host_id, variable_name)
    WHERE scope = 'host';

CREATE UNIQUE INDEX uq_other_variable
    ON automation_variables(
        inventory_id,
        scope,
        variable_name
    )
    WHERE scope NOT IN ('group', 'host');

CREATE INDEX idx_variables_inventory_scope
    ON automation_variables(inventory_id, scope);

-- ---------------------------------------------------------
-- 6. PLAYBOOKS AND PLAYS
-- ---------------------------------------------------------

CREATE TABLE playbooks (
    playbook_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    organization_id BIGINT NOT NULL
        REFERENCES organizations(organization_id)
        ON DELETE CASCADE,

    playbook_name VARCHAR(150) NOT NULL,

    description TEXT,

    version INTEGER NOT NULL DEFAULT 1,

    is_active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (organization_id, playbook_name),

    CHECK (version > 0)
);

CREATE TABLE plays (
    play_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    playbook_id BIGINT NOT NULL
        REFERENCES playbooks(playbook_id)
        ON DELETE CASCADE,

    play_name VARCHAR(150) NOT NULL,

    target_pattern VARCHAR(250) NOT NULL,

    become BOOLEAN NOT NULL DEFAULT FALSE,

    gather_facts BOOLEAN NOT NULL DEFAULT TRUE,

    execution_order INTEGER NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (playbook_id, execution_order),

    CHECK (execution_order > 0),

    CHECK (target_pattern <> '')
);

-- ---------------------------------------------------------
-- 7. TASKS AND MODULES
-- ---------------------------------------------------------

CREATE TABLE tasks (
    task_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    play_id BIGINT NOT NULL
        REFERENCES plays(play_id)
        ON DELETE CASCADE,

    task_name VARCHAR(200) NOT NULL,

    module module_type NOT NULL,

    module_arguments JSONB NOT NULL DEFAULT '{}'::JSONB,

    execution_order INTEGER NOT NULL,

    ignore_errors BOOLEAN NOT NULL DEFAULT FALSE,

    is_enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (play_id, execution_order),

    CHECK (execution_order > 0),

    CHECK (jsonb_typeof(module_arguments) = 'object'),

    CHECK (task_name <> '')
);

CREATE INDEX idx_tasks_play_order
    ON tasks(play_id, execution_order);

CREATE INDEX idx_tasks_module
    ON tasks(module);

-- ---------------------------------------------------------
-- 8. HANDLERS
-- ---------------------------------------------------------

CREATE TABLE handlers (
    handler_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    play_id BIGINT NOT NULL
        REFERENCES plays(play_id)
        ON DELETE CASCADE,

    handler_name VARCHAR(200) NOT NULL,

    module module_type NOT NULL,

    module_arguments JSONB NOT NULL DEFAULT '{}'::JSONB,

    UNIQUE (play_id, handler_name),

    CHECK (jsonb_typeof(module_arguments) = 'object')
);

CREATE TABLE task_handler_notifications (
    task_id BIGINT NOT NULL
        REFERENCES tasks(task_id)
        ON DELETE CASCADE,

    handler_id BIGINT NOT NULL
        REFERENCES handlers(handler_id)
        ON DELETE CASCADE,

    PRIMARY KEY (task_id, handler_id)
);

-- ---------------------------------------------------------
-- 9. EXECUTION RUNS
-- ---------------------------------------------------------

CREATE TABLE execution_runs (
    run_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    playbook_id BIGINT NOT NULL
        REFERENCES playbooks(playbook_id),

    inventory_id BIGINT NOT NULL
        REFERENCES inventories(inventory_id),

    execution_status execution_status NOT NULL DEFAULT 'pending',

    check_mode BOOLEAN NOT NULL DEFAULT FALSE,

    limit_pattern VARCHAR(250),

    started_at TIMESTAMPTZ,

    completed_at TIMESTAMPTZ,

    executed_by VARCHAR(150) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CHECK (
        completed_at IS NULL
        OR started_at IS NULL
        OR completed_at >= started_at
    )
);

CREATE INDEX idx_runs_status_created
    ON execution_runs(execution_status, created_at DESC);

CREATE INDEX idx_runs_playbook
    ON execution_runs(playbook_id, created_at DESC);

-- ---------------------------------------------------------
-- 10. TASK EXECUTION RESULTS
-- ---------------------------------------------------------

CREATE TABLE task_execution_results (
    result_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    run_id BIGINT NOT NULL
        REFERENCES execution_runs(run_id)
        ON DELETE CASCADE,

    task_id BIGINT NOT NULL
        REFERENCES tasks(task_id),

    host_id BIGINT NOT NULL
        REFERENCES hosts(host_id),

    task_status task_status NOT NULL DEFAULT 'pending',

    changed BOOLEAN NOT NULL DEFAULT FALSE,

    execution_message TEXT,

    started_at TIMESTAMPTZ,

    completed_at TIMESTAMPTZ,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CHECK (
        completed_at IS NULL
        OR started_at IS NULL
        OR completed_at >= started_at
    ),

    UNIQUE (run_id, task_id, host_id)
);

CREATE INDEX idx_task_results_run_status
    ON task_execution_results(run_id, task_status);

CREATE INDEX idx_task_results_host
    ON task_execution_results(host_id, created_at DESC);

-- ---------------------------------------------------------
-- 11. VARIABLE RESOLUTION
-- ---------------------------------------------------------

CREATE OR REPLACE FUNCTION resolve_inventory_variables(
    p_inventory_id BIGINT,
    p_group_id BIGINT DEFAULT NULL,
    p_host_id BIGINT DEFAULT NULL,
    p_play_variables JSONB DEFAULT '{}'::JSONB,
    p_extra_variables JSONB DEFAULT '{}'::JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    resolved JSONB := '{}'::JSONB;
    current_row RECORD;
BEGIN
    /*
     * Simplified precedence:
     * inventory < group < host < play < extra.
     *
     * Task-level variables and Ansible's complete variable
     * precedence system are outside this database function.
     */

    FOR current_row IN
        SELECT scope, variable_name, variable_value
        FROM automation_variables
        WHERE inventory_id = p_inventory_id
          AND scope IN ('global', 'inventory')
        ORDER BY CASE scope
            WHEN 'global' THEN 1
            WHEN 'inventory' THEN 2
        END
    LOOP
        resolved := jsonb_set(
            resolved,
            ARRAY[current_row.variable_name],
            current_row.variable_value,
            TRUE
        );
    END LOOP;

    IF p_group_id IS NOT NULL THEN
        FOR current_row IN
            SELECT variable_name, variable_value
            FROM automation_variables
            WHERE inventory_id = p_inventory_id
              AND scope = 'group'
              AND group_id = p_group_id
        LOOP
            resolved := jsonb_set(
                resolved,
                ARRAY[current_row.variable_name],
                current_row.variable_value,
                TRUE
            );
        END LOOP;
    END IF;

    IF p_host_id IS NOT NULL THEN
        FOR current_row IN
            SELECT variable_name, variable_value
            FROM automation_variables
            WHERE inventory_id = p_inventory_id
              AND scope = 'host'
              AND host_id = p_host_id
        LOOP
            resolved := jsonb_set(
                resolved,
                ARRAY[current_row.variable_name],
                current_row.variable_value,
                TRUE
            );
        END LOOP;
    END IF;

    IF jsonb_typeof(p_play_variables) = 'object' THEN
        resolved := resolved || p_play_variables;
    END IF;

    IF jsonb_typeof(p_extra_variables) = 'object' THEN
        resolved := resolved || p_extra_variables;
    END IF;

    RETURN resolved;
END;
$$;

-- ---------------------------------------------------------
-- 12. EXECUTION VALIDATION
-- ---------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_execution_run(
    p_run_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    run_record RECORD;
BEGIN
    SELECT
        r.run_id,
        r.playbook_id,
        r.inventory_id,
        p.is_active,
        i.is_active AS inventory_active
    INTO run_record
    FROM execution_runs r
    JOIN playbooks p
      ON p.playbook_id = r.playbook_id
    JOIN inventories i
      ON i.inventory_id = r.inventory_id
    WHERE r.run_id = p_run_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Execution run % does not exist', p_run_id;
    END IF;

    IF NOT run_record.is_active THEN
        RAISE EXCEPTION 'Playbook is inactive';
    END IF;

    IF NOT run_record.inventory_active THEN
        RAISE EXCEPTION 'Inventory is inactive';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM plays
        WHERE playbook_id = run_record.playbook_id
    ) THEN
        RAISE EXCEPTION 'Playbook has no plays';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM plays p
        JOIN tasks t ON t.play_id = p.play_id
        WHERE p.playbook_id = run_record.playbook_id
          AND t.is_enabled
    ) THEN
        RAISE EXCEPTION 'Playbook has no enabled tasks';
    END IF;

    RETURN TRUE;
END;
$$;

-- ---------------------------------------------------------
-- 13. TASK MODULE VALIDATION TRIGGER
-- ---------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_task_module_arguments()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF jsonb_typeof(NEW.module_arguments) <> 'object' THEN
        RAISE EXCEPTION 'Module arguments must be a JSON object';
    END IF;

    CASE NEW.module
        WHEN 'package' THEN
            IF NOT (
                NEW.module_arguments ? 'name'
                AND NEW.module_arguments ? 'state'
            ) THEN
                RAISE EXCEPTION
                    'Package module requires name and state';
            END IF;

            IF NEW.module_arguments->>'state'
                NOT IN ('present', 'absent') THEN
                RAISE EXCEPTION 'Invalid package state';
            END IF;

        WHEN 'service' THEN
            IF NOT (
                NEW.module_arguments ? 'name'
                AND NEW.module_arguments ? 'state'
            ) THEN
                RAISE EXCEPTION
                    'Service module requires name and state';
            END IF;

            IF NEW.module_arguments->>'state'
                NOT IN ('started', 'stopped', 'restarted', 'reloaded') THEN
                RAISE EXCEPTION 'Invalid service state';
            END IF;

        WHEN 'file' THEN
            IF NOT (
                NEW.module_arguments ? 'path'
                AND NEW.module_arguments ? 'state'
            ) THEN
                RAISE EXCEPTION
                    'File module requires path and state';
            END IF;

            IF LEFT(NEW.module_arguments->>'path', 1) <> '/' THEN
                RAISE EXCEPTION 'File path must be absolute';
            END IF;

        WHEN 'copy' THEN
            IF NOT (
                NEW.module_arguments ? 'dest'
                AND NEW.module_arguments ? 'content'
            ) THEN
                RAISE EXCEPTION
                    'Copy module requires dest and content';
            END IF;

            IF LEFT(NEW.module_arguments->>'dest', 1) <> '/' THEN
                RAISE EXCEPTION
                    'Copy destination must be absolute';
            END IF;

        WHEN 'template' THEN
            IF NOT (
                NEW.module_arguments ? 'src'
                AND NEW.module_arguments ? 'dest'
            ) THEN
                RAISE EXCEPTION
                    'Template module requires src and dest';
            END IF;

        WHEN 'debug' THEN
            NULL;

        WHEN 'command', 'shell' THEN
            IF NOT (NEW.module_arguments ? 'cmd') THEN
                RAISE EXCEPTION
                    'Command and shell modules require cmd';
            END IF;
    END CASE;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_task_arguments
BEFORE INSERT OR UPDATE OF module, module_arguments
ON tasks
FOR EACH ROW
EXECUTE FUNCTION validate_task_module_arguments();

-- ---------------------------------------------------------
-- 14. EXECUTION STATE TRANSITIONS
-- ---------------------------------------------------------

CREATE OR REPLACE FUNCTION enforce_run_state_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.execution_status = 'successful'
       AND NEW.execution_status <> 'successful' THEN
        RAISE EXCEPTION
            'Successful execution runs are terminal';
    END IF;

    IF OLD.execution_status = 'cancelled'
       AND NEW.execution_status <> 'cancelled' THEN
        RAISE EXCEPTION
            'Cancelled execution runs are terminal';
    END IF;

    IF OLD.execution_status = 'failed'
       AND NEW.execution_status NOT IN ('failed', 'running') THEN
        RAISE EXCEPTION
            'Failed runs can only be retried through running state';
    END IF;

    IF OLD.execution_status = 'pending'
       AND NEW.execution_status NOT IN ('pending', 'running', 'cancelled') THEN
        RAISE EXCEPTION
            'Invalid pending-run transition';
    END IF;

    IF OLD.execution_status = 'running'
       AND NEW.execution_status NOT IN (
           'running', 'successful', 'failed', 'cancelled'
       ) THEN
        RAISE EXCEPTION
            'Invalid running-run transition';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_execution_state_transition
BEFORE UPDATE OF execution_status
ON execution_runs
FOR EACH ROW
EXECUTE FUNCTION enforce_run_state_transition();

-- ---------------------------------------------------------
-- 15. REPORTING VIEW
-- ---------------------------------------------------------

CREATE OR REPLACE VIEW v_execution_summary AS
SELECT
    r.run_id,
    p.playbook_name,
    i.inventory_name,
    e.environment_name,
    e.environment_type,
    r.execution_status,
    r.check_mode,
    r.executed_by,
    r.started_at,
    r.completed_at,

    COUNT(tr.result_id) AS total_task_executions,

    COUNT(*) FILTER (
        WHERE tr.task_status = 'changed'
    ) AS changed_tasks,

    COUNT(*) FILTER (
        WHERE tr.task_status = 'ok'
    ) AS successful_tasks,

    COUNT(*) FILTER (
        WHERE tr.task_status = 'failed'
    ) AS failed_tasks,

    COUNT(*) FILTER (
        WHERE tr.task_status = 'skipped'
    ) AS skipped_tasks

FROM execution_runs r
JOIN playbooks p
    ON p.playbook_id = r.playbook_id
JOIN inventories i
    ON i.inventory_id = r.inventory_id
JOIN environments e
    ON e.environment_id = i.environment_id
LEFT JOIN task_execution_results tr
    ON tr.run_id = r.run_id

GROUP BY
    r.run_id,
    p.playbook_name,
    i.inventory_name,
    e.environment_name,
    e.environment_type;

-- ---------------------------------------------------------
-- 16. EXECUTION PROCEDURE
-- ---------------------------------------------------------

CREATE OR REPLACE PROCEDURE start_execution(
    p_run_id BIGINT
)
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM validate_execution_run(p_run_id);

    UPDATE execution_runs
    SET
        execution_status = 'running',
        started_at = COALESCE(started_at, CURRENT_TIMESTAMP)
    WHERE run_id = p_run_id
      AND execution_status IN ('pending', 'failed');

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Execution run cannot be started from its current state';
    END IF;
END;
$$;

CREATE OR REPLACE PROCEDURE finish_execution(
    p_run_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    failed_count BIGINT;
BEGIN
    SELECT COUNT(*)
    INTO failed_count
    FROM task_execution_results
    WHERE run_id = p_run_id
      AND task_status = 'failed';

    UPDATE execution_runs
    SET
        execution_status = CASE
            WHEN failed_count > 0 THEN 'failed'::execution_status
            ELSE 'successful'::execution_status
        END,
        completed_at = CURRENT_TIMESTAMP
    WHERE run_id = p_run_id
      AND execution_status = 'running';

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Only running executions can be completed';
    END IF;
END;
$$;

-- ---------------------------------------------------------
-- 17. SAMPLE ORGANIZATION AND ENVIRONMENTS
-- ---------------------------------------------------------

INSERT INTO organizations (organization_name)
VALUES ('Infrastructure Engineering')
RETURNING organization_id;

INSERT INTO environments (
    organization_id,
    environment_name,
    environment_type,
    description
)
VALUES
(
    1,
    'Production',
    'production',
    'Production web and database infrastructure'
),
(
    1,
    'Testing',
    'testing',
    'Infrastructure integration testing'
);

INSERT INTO inventories (
    environment_id,
    inventory_name,
    description
)
VALUES
(
    1,
    'production_inventory',
    'Production infrastructure inventory'
),
(
    2,
    'testing_inventory',
    'Testing infrastructure inventory'
);

-- ---------------------------------------------------------
-- 18. SAMPLE INVENTORY GROUPS
-- ---------------------------------------------------------

INSERT INTO inventory_groups (
    inventory_id,
    group_name,
    description
)
VALUES
(1, 'webservers', 'Web application servers'),
(1, 'database', 'Database servers'),
(2, 'test_webservers', 'Testing web servers');

-- ---------------------------------------------------------
-- 19. SAMPLE HOSTS
-- ---------------------------------------------------------

INSERT INTO hosts (
    inventory_id,
    hostname,
    ansible_host,
    ssh_user,
    ssh_port
)
VALUES
(1, 'web01', '192.0.2.10', 'automation', 22),
(1, 'web02', '192.0.2.11', 'automation', 22),
(1, 'db01', '192.0.2.20', 'automation', 22),
(2, 'test-web01', '192.0.2.30', 'automation', 2222);

-- ---------------------------------------------------------
-- 20. GROUP MEMBERSHIPS
-- ---------------------------------------------------------

INSERT INTO group_memberships (
    group_id,
    host_id,
    inventory_id
)
VALUES
(1, 1, 1),
(1, 2, 1),
(2, 3, 1),
(3, 4, 2);

-- ---------------------------------------------------------
-- 21. SAMPLE VARIABLES
-- ---------------------------------------------------------

INSERT INTO automation_variables (
    inventory_id,
    scope,
    variable_name,
    variable_value
)
VALUES
(1, 'inventory', 'deployment_environment', '"production"'),
(1, 'inventory', 'ansible_python_interpreter', '"/usr/bin/python3"'),
(1, 'global', 'organization', '"Infrastructure Engineering"');

INSERT INTO automation_variables (
    inventory_id,
    scope,
    group_id,
    variable_name,
    variable_value
)
VALUES
(1, 'group', 1, 'web_package', '"nginx"'),
(1, 'group', 1, 'web_service', '"nginx"'),
(1, 'group', 2, 'database_package', '"postgresql"');

INSERT INTO automation_variables (
    inventory_id,
    scope,
    host_id,
    variable_name,
    variable_value
)
VALUES
(1, 'host', 1, 'server_role', '"primary"'),
(1, 'host', 2, 'server_role', '"secondary"'),
(1, 'host', 3, 'server_role', '"database"');

INSERT INTO automation_variables (
    inventory_id,
    scope,
    variable_name,
    variable_value,
    is_sensitive
)
VALUES
(1, 'extra', 'deployment_environment', '"staging"', FALSE);

-- Sensitive values should be encrypted or stored in an external
-- secrets manager in production. This schema does not store passwords.

-- ---------------------------------------------------------
-- 22. SAMPLE PLAYBOOK
-- ---------------------------------------------------------

INSERT INTO playbooks (
    organization_id,
    playbook_name,
    description,
    version
)
VALUES
(
    1,
    'configure_web_infrastructure',
    'Install and configure Nginx on web servers',
    1
);

INSERT INTO plays (
    playbook_id,
    play_name,
    target_pattern,
    become,
    gather_facts,
    execution_order
)
VALUES
(
    1,
    'Configure production web servers',
    'webservers',
    TRUE,
    TRUE,
    1
);

-- ---------------------------------------------------------
-- 23. SAMPLE TASKS
-- ---------------------------------------------------------

INSERT INTO tasks (
    play_id,
    task_name,
    module,
    module_arguments,
    execution_order
)
VALUES
(
    1,
    'Install Nginx',
    'package',
    '{"name":"nginx","state":"present"}',
    1
),
(
    1,
    'Start Nginx',
    'service',
    '{"name":"nginx","state":"started","enabled":true}',
    2
),
(
    1,
    'Create application directory',
    'file',
    '{"path":"/opt/ansible-demo","state":"directory","mode":"0755"}',
    3
),
(
    1,
    'Deploy application configuration',
    'copy',
    '{
        "dest":"/opt/ansible-demo/application.conf",
        "content":"environment=production",
        "mode":"0644"
    }',
    4
),
(
    1,
    'Display deployment information',
    'debug',
    '{"msg":"Web infrastructure configured"}',
    5
);

-- ---------------------------------------------------------
-- 24. HANDLERS AND NOTIFICATIONS
-- ---------------------------------------------------------

INSERT INTO handlers (
    play_id,
    handler_name,
    module,
    module_arguments
)
VALUES
(
    1,
    'Restart Nginx',
    'service',
    '{"name":"nginx","state":"restarted"}'
);

INSERT INTO task_handler_notifications (
    task_id,
    handler_id
)
VALUES
(1, 1);

-- ---------------------------------------------------------
-- 25. EXECUTION RECORDS
-- ---------------------------------------------------------

INSERT INTO execution_runs (
    playbook_id,
    inventory_id,
    execution_status,
    check_mode,
    executed_by
)
VALUES
(1, 1, 'pending', FALSE, 'automation-admin'),
(1, 1, 'pending', TRUE, 'deployment-auditor');

-- ---------------------------------------------------------
-- 26. SAMPLE EXECUTION RESULTS
-- ---------------------------------------------------------

INSERT INTO task_execution_results (
    run_id,
    task_id,
    host_id,
    task_status,
    changed,
    execution_message
)
VALUES
(1, 1, 1, 'changed', TRUE, 'Nginx package installed'),
(1, 2, 1, 'ok', FALSE, 'Nginx already running'),
(1, 3, 1, 'changed', TRUE, 'Application directory created'),
(1, 4, 1, 'ok', FALSE, 'Configuration already deployed'),
(1, 5, 1, 'ok', FALSE, 'Deployment information displayed'),

(1, 1, 2, 'changed', TRUE, 'Nginx package installed'),
(1, 2, 2, 'failed', FALSE, 'Service startup failed'),

(2, 1, 1, 'changed', TRUE, 'Check mode predicts package installation'),
(2, 2, 1, 'ok', FALSE, 'Service already running');

-- ---------------------------------------------------------
-- 27. TRANSACTIONAL EXECUTION EXAMPLE
-- ---------------------------------------------------------

DO $$
BEGIN
    PERFORM start_execution(1);

    RAISE NOTICE 'Execution run 1 started';
END;
$$;

DO $$
BEGIN
    PERFORM finish_execution(1);

    RAISE NOTICE 'Execution run 1 completed';
END;
$$;

-- ---------------------------------------------------------
-- 28. RETRIEVAL QUERIES
-- ---------------------------------------------------------

-- Inventory groups and their hosts.
SELECT
    i.inventory_name,
    g.group_name,
    h.hostname,
    h.ansible_host,
    h.ssh_user,
    h.ssh_port,
    h.status
FROM inventories i
JOIN inventory_groups g
    ON g.inventory_id = i.inventory_id
JOIN group_memberships gm
    ON gm.group_id = g.group_id
JOIN hosts h
    ON h.host_id = gm.host_id
ORDER BY i.inventory_name, g.group_name, h.hostname;

-- Playbook tasks in execution order.
SELECT
    p.playbook_name,
    pl.play_name,
    t.execution_order,
    t.task_name,
    t.module,
    t.module_arguments
FROM playbooks p
JOIN plays pl
    ON pl.playbook_id = p.playbook_id
JOIN tasks t
    ON t.play_id = pl.play_id
WHERE p.playbook_id = 1
ORDER BY pl.execution_order, t.execution_order;

-- ---------------------------------------------------------
-- 29. VARIABLE PRECEDENCE QUERY
-- ---------------------------------------------------------

SELECT resolve_inventory_variables(
    1,
    1,
    1,
    '{"deployment_environment":"staging","application_port":8080}'::JSONB,
    '{"deployment_environment":"production","debug_enabled":false}'::JSONB
) AS resolved_variables;

-- ---------------------------------------------------------
-- 30. TASK VALIDATION QUERY
-- ---------------------------------------------------------

SELECT
    task_name,
    module,
    CASE
        WHEN module_arguments = '{}'::JSONB
            AND module <> 'debug'
        THEN 'CHECK REQUIRED ARGUMENTS'
        WHEN jsonb_typeof(module_arguments) <> 'object'
        THEN 'INVALID ARGUMENT FORMAT'
        ELSE 'CONFIGURATION STRUCTURE VALID'
    END AS validation_result
FROM tasks
ORDER BY play_id, execution_order;

-- ---------------------------------------------------------
-- 31. AGGREGATION AND EXECUTION REPORT
-- ---------------------------------------------------------

SELECT
    run_id,
    playbook_name,
    inventory_name,
    execution_status,
    check_mode,
    total_task_executions,
    changed_tasks,
    successful_tasks,
    failed_tasks,
    skipped_tasks
FROM v_execution_summary
ORDER BY run_id;

-- ---------------------------------------------------------
-- 32. FAILURE ANALYSIS
-- ---------------------------------------------------------

SELECT
    r.run_id,
    h.hostname,
    t.task_name,
    t.module,
    tr.execution_message,
    tr.created_at
FROM task_execution_results tr
JOIN execution_runs r
    ON r.run_id = tr.run_id
JOIN hosts h
    ON h.host_id = tr.host_id
JOIN tasks t
    ON t.task_id = tr.task_id
WHERE tr.task_status = 'failed'
ORDER BY tr.created_at DESC;

-- ---------------------------------------------------------
-- 33. CTE: INVENTORY CAPACITY
-- ---------------------------------------------------------

WITH host_counts AS (
    SELECT
        inventory_id,
        COUNT(*) AS total_hosts,
        COUNT(*) FILTER (
            WHERE status = 'active'
        ) AS active_hosts,
        COUNT(*) FILTER (
            WHERE status = 'maintenance'
        ) AS maintenance_hosts,
        COUNT(*) FILTER (
            WHERE status = 'disabled'
        ) AS disabled_hosts
    FROM hosts
    GROUP BY inventory_id
)
SELECT
    i.inventory_name,
    COALESCE(hc.total_hosts, 0) AS total_hosts,
    COALESCE(hc.active_hosts, 0) AS active_hosts,
    COALESCE(hc.maintenance_hosts, 0) AS maintenance_hosts,
    COALESCE(hc.disabled_hosts, 0) AS disabled_hosts
FROM inventories i
LEFT JOIN host_counts hc
    ON hc.inventory_id = i.inventory_id
ORDER BY i.inventory_name;

-- ---------------------------------------------------------
-- 34. ELIGIBILITY DETERMINATION
-- ---------------------------------------------------------

SELECT
    r.run_id,
    CASE
        WHEN r.execution_status NOT IN ('pending', 'failed')
            THEN 'NOT ELIGIBLE: INVALID RUN STATE'
        WHEN NOT p.is_active
            THEN 'NOT ELIGIBLE: INACTIVE PLAYBOOK'
        WHEN NOT i.is_active
            THEN 'NOT ELIGIBLE: INACTIVE INVENTORY'
        WHEN NOT EXISTS (
            SELECT 1
            FROM plays pl
            JOIN tasks t ON t.play_id = pl.play_id
            WHERE pl.playbook_id = r.playbook_id
              AND t.is_enabled
        )
            THEN 'NOT ELIGIBLE: NO ENABLED TASKS'
        ELSE 'ELIGIBLE FOR EXECUTION'
    END AS eligibility
FROM execution_runs r
JOIN playbooks p
    ON p.playbook_id = r.playbook_id
JOIN inventories i
    ON i.inventory_id = r.inventory_id
ORDER BY r.run_id;

-- ---------------------------------------------------------
-- 35. HANDLER NOTIFICATION REPORT
-- ---------------------------------------------------------

SELECT
    t.task_name,
    h.handler_name,
    h.module,
    h.module_arguments
FROM task_handler_notifications n
JOIN tasks t
    ON t.task_id = n.task_id
JOIN handlers h
    ON h.handler_id = n.handler_id
ORDER BY t.task_name;

-- ---------------------------------------------------------
-- 36. WINDOW FUNCTION: LATEST RUN PER PLAYBOOK
-- ---------------------------------------------------------

WITH ranked_runs AS (
    SELECT
        r.*,
        ROW_NUMBER() OVER (
            PARTITION BY r.playbook_id
            ORDER BY r.created_at DESC, r.run_id DESC
        ) AS row_number
    FROM execution_runs r
)
SELECT
    p.playbook_name,
    rr.run_id,
    rr.execution_status,
    rr.check_mode,
    rr.created_at
FROM ranked_runs rr
JOIN playbooks p
    ON p.playbook_id = rr.playbook_id
WHERE rr.row_number = 1;

-- ---------------------------------------------------------
-- 37. PERFORMANCE AND SECURITY NOTES
-- ---------------------------------------------------------

/*
 * Performance:
 * - Inventory lookups use inventory and status indexes.
 * - Group membership queries use composite primary keys.
 * - JSONB stores module arguments and structured variables.
 * - Execution reports use run and status indexes.
 * - Large execution histories should be partitioned by time.
 *
 * Security:
 * - Do not store plaintext SSH passwords or private keys.
 * - Sensitive variables require encryption or external secret storage.
 * - Restrict access to production inventories and execution records.
 * - Use PostgreSQL roles and least-privilege grants.
 * - Validate command and shell arguments before execution.
 * - Do not interpret this database as an operating-system sandbox.
 *
 * Operational distinction:
 * - Inventory describes target hosts.
 * - Playbooks describe desired automation.
 * - Tasks invoke modules.
 * - Variables provide configuration.
 * - Execution records provide audit history.
 * - PostgreSQL stores the model; Ansible performs actual automation.
 */

COMMIT;
