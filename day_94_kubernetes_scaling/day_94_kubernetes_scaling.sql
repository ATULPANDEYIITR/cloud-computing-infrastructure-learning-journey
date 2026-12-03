/*
 * Kubernetes Scaling and Resource Governance Database
 *
 * PostgreSQL 15+
 *
 * Models:
 *   - Kubernetes clusters
 *   - Worker nodes
 *   - Deployments
 *   - Pods
 *   - Resource requests and limits
 *   - HPA policies
 *   - VPA recommendations
 *   - Cluster Autoscaler policies
 *   - Metrics snapshots
 *   - Scaling events
 *   - Scheduling decisions
 *   - Resource-limit violations
 *   - Capacity and operational reporting
 *
 * All CPU values use millicores.
 * Memory values use MiB.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS k8s_scaling;

SET search_path TO k8s_scaling, public;

-- ============================================================
-- 1. DOMAIN TYPES
-- ============================================================

CREATE TYPE node_status AS ENUM (
    'READY',
    'NOT_READY',
    'CORDONED',
    'DRAINING'
);

CREATE TYPE pod_status AS ENUM (
    'PENDING',
    'RUNNING',
    'SUCCEEDED',
    'FAILED',
    'OOM_KILLED',
    'UNSCHEDULABLE'
);

CREATE TYPE scaling_type AS ENUM (
    'HPA',
    'VPA',
    'CLUSTER_AUTOSCALER'
);

CREATE TYPE scaling_event_status AS ENUM (
    'REQUESTED',
    'APPLIED',
    'REJECTED',
    'FAILED'
);

CREATE TYPE metric_type AS ENUM (
    'CPU',
    'MEMORY'
);

-- ============================================================
-- 2. CLUSTERS
-- ============================================================

CREATE TABLE clusters (
    cluster_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_name VARCHAR(100) NOT NULL UNIQUE,

    environment VARCHAR(30) NOT NULL
        CHECK (
            environment IN (
                'development',
                'testing',
                'staging',
                'production'
            )
        ),

    region VARCHAR(80) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================================
-- 3. NODES
-- ============================================================

CREATE TABLE nodes (
    node_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id),

    node_name VARCHAR(120) NOT NULL,

    cpu_capacity_millicores INTEGER NOT NULL
        CHECK (cpu_capacity_millicores > 0),

    memory_capacity_mib INTEGER NOT NULL
        CHECK (memory_capacity_mib > 0),

    cpu_allocatable_millicores INTEGER NOT NULL
        CHECK (cpu_allocatable_millicores > 0),

    memory_allocatable_mib INTEGER NOT NULL
        CHECK (memory_allocatable_mib > 0),

    status node_status NOT NULL DEFAULT 'READY',

    provisioned_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(cluster_id, node_name),

    CHECK (
        cpu_allocatable_millicores <= cpu_capacity_millicores
    ),

    CHECK (
        memory_allocatable_mib <= memory_capacity_mib
    )
);

CREATE INDEX idx_nodes_cluster_status
    ON nodes(cluster_id, status);

-- ============================================================
-- 4. DEPLOYMENTS
-- ============================================================

CREATE TABLE deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id),

    deployment_name VARCHAR(120) NOT NULL,

    namespace VARCHAR(63) NOT NULL,

    desired_replicas INTEGER NOT NULL DEFAULT 1
        CHECK (desired_replicas >= 0),

    minimum_replicas INTEGER NOT NULL DEFAULT 1
        CHECK (minimum_replicas >= 1),

    maximum_replicas INTEGER NOT NULL DEFAULT 10
        CHECK (maximum_replicas >= minimum_replicas),

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(cluster_id, namespace, deployment_name),

    CHECK (
        desired_replicas BETWEEN minimum_replicas
        AND maximum_replicas
    )
);

CREATE INDEX idx_deployments_cluster_namespace
    ON deployments(cluster_id, namespace);

-- ============================================================
-- 5. PODS
-- ============================================================

CREATE TABLE pods (
    pod_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id),

    node_id BIGINT
        REFERENCES nodes(node_id),

    pod_name VARCHAR(150) NOT NULL UNIQUE,

    status pod_status NOT NULL DEFAULT 'PENDING',

    cpu_request_millicores INTEGER NOT NULL
        CHECK (cpu_request_millicores > 0),

    memory_request_mib INTEGER NOT NULL
        CHECK (memory_request_mib > 0),

    cpu_limit_millicores INTEGER NOT NULL
        CHECK (cpu_limit_millicores > 0),

    memory_limit_mib INTEGER NOT NULL
        CHECK (memory_limit_mib > 0),

    actual_cpu_millicores INTEGER NOT NULL DEFAULT 0
        CHECK (actual_cpu_millicores >= 0),

    actual_memory_mib INTEGER NOT NULL DEFAULT 0
        CHECK (actual_memory_mib >= 0),

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (
        cpu_request_millicores <= cpu_limit_millicores
    ),

    CHECK (
        memory_request_mib <= memory_limit_mib
    )
);

CREATE INDEX idx_pods_deployment_status
    ON pods(deployment_id, status);

CREATE INDEX idx_pods_node_status
    ON pods(node_id, status);

-- ============================================================
-- 6. HORIZONTAL POD AUTOSCALER
-- ============================================================

CREATE TABLE hpa_policies (
    hpa_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL UNIQUE
        REFERENCES deployments(deployment_id),

    minimum_replicas INTEGER NOT NULL
        CHECK (minimum_replicas >= 1),

    maximum_replicas INTEGER NOT NULL
        CHECK (maximum_replicas >= minimum_replicas),

    target_cpu_utilization NUMERIC(5,2) NOT NULL
        CHECK (
            target_cpu_utilization > 0
            AND target_cpu_utilization <= 100
        ),

    target_memory_utilization NUMERIC(5,2)
        CHECK (
            target_memory_utilization > 0
            AND target_memory_utilization <= 100
        ),

    stabilization_window_seconds INTEGER NOT NULL DEFAULT 300
        CHECK (stabilization_window_seconds >= 0),

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================================
-- 7. VERTICAL POD AUTOSCALER
-- ============================================================

CREATE TABLE vpa_policies (
    vpa_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL UNIQUE
        REFERENCES deployments(deployment_id),

    minimum_cpu_millicores INTEGER NOT NULL
        CHECK (minimum_cpu_millicores > 0),

    maximum_cpu_millicores INTEGER NOT NULL
        CHECK (
            maximum_cpu_millicores >= minimum_cpu_millicores
        ),

    minimum_memory_mib INTEGER NOT NULL
        CHECK (minimum_memory_mib > 0),

    maximum_memory_mib INTEGER NOT NULL
        CHECK (
            maximum_memory_mib >= minimum_memory_mib
        ),

    safety_factor NUMERIC(4,2) NOT NULL DEFAULT 1.20
        CHECK (safety_factor >= 1.00),

    update_mode VARCHAR(20) NOT NULL DEFAULT 'Auto'
        CHECK (
            update_mode IN (
                'Off',
                'Initial',
                'Recreate',
                'InPlaceOrRecreate',
                'Auto'
            )
        ),

    enabled BOOLEAN NOT NULL DEFAULT TRUE
);

-- ============================================================
-- 8. CLUSTER AUTOSCALER
-- ============================================================

CREATE TABLE cluster_autoscaler_policies (
    ca_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL UNIQUE
        REFERENCES clusters(cluster_id),

    minimum_nodes INTEGER NOT NULL
        CHECK (minimum_nodes >= 1),

    maximum_nodes INTEGER NOT NULL
        CHECK (maximum_nodes >= minimum_nodes),

    scale_down_delay_seconds INTEGER NOT NULL DEFAULT 600
        CHECK (scale_down_delay_seconds >= 0),

    scale_down_enabled BOOLEAN NOT NULL DEFAULT TRUE,

    enabled BOOLEAN NOT NULL DEFAULT TRUE
);

-- ============================================================
-- 9. METRICS
-- ============================================================

CREATE TABLE metrics_snapshots (
    metric_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id),

    metric_time TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    average_cpu_utilization NUMERIC(7,2) NOT NULL
        CHECK (average_cpu_utilization >= 0),

    average_memory_utilization NUMERIC(7,2) NOT NULL
        CHECK (average_memory_utilization >= 0),

    active_replicas INTEGER NOT NULL
        CHECK (active_replicas >= 0),

    UNIQUE(deployment_id, metric_time)
);

CREATE INDEX idx_metrics_deployment_time
    ON metrics_snapshots(deployment_id, metric_time DESC);

-- ============================================================
-- 10. VPA RECOMMENDATIONS
-- ============================================================

CREATE TABLE vpa_recommendations (
    recommendation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id),

    observed_cpu_millicores INTEGER NOT NULL
        CHECK (observed_cpu_millicores >= 0),

    observed_memory_mib INTEGER NOT NULL
        CHECK (observed_memory_mib >= 0),

    recommended_cpu_millicores INTEGER NOT NULL
        CHECK (recommended_cpu_millicores > 0),

    recommended_memory_mib INTEGER NOT NULL
        CHECK (recommended_memory_mib > 0),

    generated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================================
-- 11. SCALING EVENTS
-- ============================================================

CREATE TABLE scaling_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id),

    deployment_id BIGINT
        REFERENCES deployments(deployment_id),

    scaling_category scaling_type NOT NULL,

    event_status scaling_event_status NOT NULL DEFAULT 'REQUESTED',

    previous_value INTEGER,

    desired_value INTEGER,

    reason TEXT NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (
        previous_value IS NULL OR previous_value >= 0
    ),

    CHECK (
        desired_value IS NULL OR desired_value >= 0
    )
);

CREATE INDEX idx_scaling_events_cluster_time
    ON scaling_events(cluster_id, created_at DESC);

-- ============================================================
-- 12. ADMISSION VALIDATION FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION validate_pod_resources()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.cpu_request_millicores > NEW.cpu_limit_millicores THEN
        RAISE EXCEPTION
            'CPU request % exceeds limit %',
            NEW.cpu_request_millicores,
            NEW.cpu_limit_millicores;
    END IF;

    IF NEW.memory_request_mib > NEW.memory_limit_mib THEN
        RAISE EXCEPTION
            'Memory request % exceeds limit %',
            NEW.memory_request_mib,
            NEW.memory_limit_mib;
    END IF;

    IF NEW.actual_memory_mib > NEW.memory_limit_mib THEN
        NEW.status := 'OOM_KILLED';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_pod_resources
BEFORE INSERT OR UPDATE OF
    cpu_request_millicores,
    memory_request_mib,
    cpu_limit_millicores,
    memory_limit_mib,
    actual_memory_mib
ON pods
FOR EACH ROW
EXECUTE FUNCTION validate_pod_resources();

-- ============================================================
-- 13. NODE CAPACITY VALIDATION
-- ============================================================

CREATE OR REPLACE FUNCTION validate_pod_node()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    target_node nodes%ROWTYPE;
    deployment_cluster BIGINT;
    existing_cpu BIGINT;
    existing_memory BIGINT;
BEGIN
    IF NEW.node_id IS NULL THEN
        RETURN NEW;
    END IF;

    SELECT cluster_id
    INTO deployment_cluster
    FROM deployments
    WHERE deployment_id = NEW.deployment_id;

    SELECT *
    INTO target_node
    FROM nodes
    WHERE node_id = NEW.node_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Target node does not exist';
    END IF;

    IF target_node.cluster_id <> deployment_cluster THEN
        RAISE EXCEPTION
            'Pod and node belong to different clusters';
    END IF;

    IF target_node.status <> 'READY' THEN
        RAISE EXCEPTION 'Node is not ready for scheduling';
    END IF;

    SELECT
        COALESCE(SUM(cpu_request_millicores), 0),
        COALESCE(SUM(memory_request_mib), 0)
    INTO existing_cpu, existing_memory
    FROM pods
    WHERE node_id = NEW.node_id
      AND status IN ('RUNNING', 'PENDING')
      AND pod_id <> COALESCE(NEW.pod_id, -1);

    IF existing_cpu + NEW.cpu_request_millicores
        > target_node.cpu_allocatable_millicores THEN

        RAISE EXCEPTION 'Insufficient allocatable CPU on node %',
            target_node.node_name;
    END IF;

    IF existing_memory + NEW.memory_request_mib
        > target_node.memory_allocatable_mib THEN

        RAISE EXCEPTION 'Insufficient allocatable memory on node %',
            target_node.node_name;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_pod_node
BEFORE INSERT OR UPDATE OF node_id, status
ON pods
FOR EACH ROW
EXECUTE FUNCTION validate_pod_node();

-- ============================================================
-- 14. HPA RECOMMENDATION FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION calculate_hpa_replicas(
    p_deployment_id BIGINT
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    policy hpa_policies%ROWTYPE;
    metrics metrics_snapshots%ROWTYPE;
    cpu_recommendation INTEGER;
    memory_recommendation INTEGER;
    desired INTEGER;
BEGIN
    SELECT *
    INTO policy
    FROM hpa_policies
    WHERE deployment_id = p_deployment_id
      AND enabled = TRUE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No enabled HPA policy found';
    END IF;

    SELECT *
    INTO metrics
    FROM metrics_snapshots
    WHERE deployment_id = p_deployment_id
    ORDER BY metric_time DESC
    LIMIT 1;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No metrics available for deployment';
    END IF;

    IF metrics.active_replicas < 1 THEN
        RAISE EXCEPTION 'Active replica count must be positive';
    END IF;

    cpu_recommendation := CEIL(
        metrics.active_replicas
        * metrics.average_cpu_utilization
        / policy.target_cpu_utilization
    )::INTEGER;

    memory_recommendation := metrics.active_replicas;

    IF policy.target_memory_utilization IS NOT NULL THEN
        memory_recommendation := CEIL(
            metrics.active_replicas
            * metrics.average_memory_utilization
            / policy.target_memory_utilization
        )::INTEGER;
    END IF;

    desired := GREATEST(
        cpu_recommendation,
        memory_recommendation
    );

    RETURN GREATEST(
        policy.minimum_replicas,
        LEAST(policy.maximum_replicas, desired)
    );
END;
$$;

-- ============================================================
-- 15. VPA RECOMMENDATION FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION calculate_vpa_recommendation(
    p_deployment_id BIGINT,
    p_observed_cpu INTEGER,
    p_observed_memory INTEGER
)
RETURNS TABLE (
    recommended_cpu INTEGER,
    recommended_memory INTEGER
)
LANGUAGE plpgsql
AS $$
DECLARE
    policy vpa_policies%ROWTYPE;
BEGIN
    IF p_observed_cpu < 0 OR p_observed_memory < 0 THEN
        RAISE EXCEPTION 'Observed usage cannot be negative';
    END IF;

    SELECT *
    INTO policy
    FROM vpa_policies
    WHERE deployment_id = p_deployment_id
      AND enabled = TRUE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No enabled VPA policy found';
    END IF;

    RETURN QUERY
    SELECT
        GREATEST(
            policy.minimum_cpu_millicores,
            LEAST(
                policy.maximum_cpu_millicores,
                CEIL(
                    p_observed_cpu * policy.safety_factor
                )::INTEGER
            )
        ),
        GREATEST(
            policy.minimum_memory_mib,
            LEAST(
                policy.maximum_memory_mib,
                CEIL(
                    p_observed_memory * policy.safety_factor
                )::INTEGER
            )
        );
END;
$$;

-- ============================================================
-- 16. ELIGIBILITY REPORT
-- ============================================================

CREATE OR REPLACE VIEW deployment_scaling_status AS
SELECT
    d.deployment_id,
    d.deployment_name,
    d.namespace,
    d.cluster_id,
    d.desired_replicas,
    d.minimum_replicas,
    d.maximum_replicas,

    COUNT(p.pod_id) FILTER (
        WHERE p.status = 'RUNNING'
    ) AS running_pods,

    COUNT(p.pod_id) FILTER (
        WHERE p.status = 'PENDING'
    ) AS pending_pods,

    COUNT(p.pod_id) FILTER (
        WHERE p.status = 'OOM_KILLED'
    ) AS oom_killed_pods,

    COUNT(p.pod_id) FILTER (
        WHERE p.status = 'UNSCHEDULABLE'
    ) AS unschedulable_pods

FROM deployments d

LEFT JOIN pods p
    ON p.deployment_id = d.deployment_id

GROUP BY
    d.deployment_id,
    d.deployment_name,
    d.namespace,
    d.cluster_id,
    d.desired_replicas,
    d.minimum_replicas,
    d.maximum_replicas;

-- ============================================================
-- 17. CLUSTER CAPACITY REPORT
-- ============================================================

CREATE OR REPLACE VIEW cluster_capacity_report AS
SELECT
    c.cluster_id,
    c.cluster_name,

    COUNT(n.node_id) FILTER (
        WHERE n.status = 'READY'
    ) AS ready_nodes,

    COALESCE(SUM(n.cpu_allocatable_millicores)
        FILTER (WHERE n.status = 'READY'), 0)
        AS total_cpu_allocatable,

    COALESCE(SUM(n.memory_allocatable_mib)
        FILTER (WHERE n.status = 'READY'), 0)
        AS total_memory_allocatable,

    COALESCE(SUM(p.cpu_request_millicores)
        FILTER (WHERE p.status IN ('RUNNING', 'PENDING')), 0)
        AS allocated_cpu,

    COALESCE(SUM(p.memory_request_mib)
        FILTER (WHERE p.status IN ('RUNNING', 'PENDING')), 0)
        AS allocated_memory

FROM clusters c

LEFT JOIN nodes n
    ON n.cluster_id = c.cluster_id

LEFT JOIN pods p
    ON p.node_id = n.node_id

GROUP BY c.cluster_id, c.cluster_name;

-- ============================================================
-- 18. HPA WORKFLOW PROCEDURE
-- ============================================================

CREATE OR REPLACE PROCEDURE process_hpa(
    p_deployment_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    desired INTEGER;
    previous INTEGER;
    cluster BIGINT;
BEGIN
    SELECT desired_replicas, cluster_id
    INTO previous, cluster
    FROM deployments
    WHERE deployment_id = p_deployment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deployment not found';
    END IF;

    desired := calculate_hpa_replicas(p_deployment_id);

    INSERT INTO scaling_events (
        cluster_id,
        deployment_id,
        scaling_category,
        event_status,
        previous_value,
        desired_value,
        reason
    )
    VALUES (
        cluster,
        p_deployment_id,
        'HPA',
        'REQUESTED',
        previous,
        desired,
        'Replica recommendation calculated from utilization metrics'
    );

    UPDATE deployments
    SET desired_replicas = desired
    WHERE deployment_id = p_deployment_id;

    UPDATE scaling_events
    SET event_status = 'APPLIED'
    WHERE event_id = (
        SELECT MAX(event_id)
        FROM scaling_events
        WHERE deployment_id = p_deployment_id
          AND scaling_category = 'HPA'
    );

    RAISE NOTICE
        'Deployment % replicas changed from % to %',
        p_deployment_id,
        previous,
        desired;
END;
$$;

-- ============================================================
-- 19. SAMPLE CLUSTER DATA
-- ============================================================

INSERT INTO clusters (
    cluster_name,
    environment,
    region
)
VALUES (
    'production-cluster',
    'production',
    'ap-south-1'
);

INSERT INTO nodes (
    cluster_id,
    node_name,
    cpu_capacity_millicores,
    memory_capacity_mib,
    cpu_allocatable_millicores,
    memory_allocatable_mib
)
VALUES
(
    1,
    'worker-01',
    4000,
    8192,
    3500,
    7168
),
(
    1,
    'worker-02',
    4000,
    8192,
    3500,
    7168
);

INSERT INTO deployments (
    cluster_id,
    deployment_name,
    namespace,
    desired_replicas,
    minimum_replicas,
    maximum_replicas
)
VALUES
(
    1,
    'api-service',
    'production',
    3,
    2,
    10
),
(
    1,
    'batch-worker',
    'production',
    2,
    1,
    6
);

-- ============================================================
-- 20. SAMPLE PODS
-- ============================================================

INSERT INTO pods (
    deployment_id,
    node_id,
    pod_name,
    status,
    cpu_request_millicores,
    memory_request_mib,
    cpu_limit_millicores,
    memory_limit_mib,
    actual_cpu_millicores,
    actual_memory_mib
)
VALUES
(
    1, 1, 'api-pod-01', 'RUNNING',
    250, 256, 1000, 512, 200, 300
),
(
    1, 1, 'api-pod-02', 'RUNNING',
    250, 256, 1000, 512, 300, 350
),
(
    1, 2, 'api-pod-03', 'RUNNING',
    250, 256, 1000, 512, 450, 400
),
(
    2, 2, 'batch-pod-01', 'RUNNING',
    500, 512, 1500, 1024, 900, 800
);

-- ============================================================
-- 21. SAMPLE AUTOSCALER POLICIES
-- ============================================================

INSERT INTO hpa_policies (
    deployment_id,
    minimum_replicas,
    maximum_replicas,
    target_cpu_utilization,
    target_memory_utilization
)
VALUES
(
    1,
    2,
    10,
    60,
    75
);

INSERT INTO vpa_policies (
    deployment_id,
    minimum_cpu_millicores,
    maximum_cpu_millicores,
    minimum_memory_mib,
    maximum_memory_mib,
    safety_factor,
    update_mode
)
VALUES
(
    1,
    100,
    2000,
    128,
    4096,
    1.20,
    'Auto'
),
(
    2,
    100,
    3000,
    256,
    8192,
    1.25,
    'Recreate'
);

INSERT INTO cluster_autoscaler_policies (
    cluster_id,
    minimum_nodes,
    maximum_nodes,
    scale_down_delay_seconds,
    scale_down_enabled
)
VALUES (
    1,
    1,
    5,
    600,
    TRUE
);

-- ============================================================
-- 22. SAMPLE METRICS
-- ============================================================

INSERT INTO metrics_snapshots (
    deployment_id,
    average_cpu_utilization,
    average_memory_utilization,
    active_replicas
)
VALUES
(
    1,
    90,
    80,
    3
),
(
    2,
    35,
    45,
    2
);

-- ============================================================
-- 23. VPA RECOMMENDATION RECORDING
-- ============================================================

INSERT INTO vpa_recommendations (
    deployment_id,
    observed_cpu_millicores,
    observed_memory_mib,
    recommended_cpu_millicores,
    recommended_memory_mib
)
SELECT
    1,
    450,
    700,
    recommended_cpu,
    recommended_memory
FROM calculate_vpa_recommendation(
    1,
    450,
    700
);

-- ============================================================
-- 24. HPA TRANSACTION
-- ============================================================

SAVEPOINT before_hpa;

CALL process_hpa(1);

-- ============================================================
-- 25. RETRIEVAL QUERIES
-- ============================================================

SELECT *
FROM deployment_scaling_status
ORDER BY deployment_name;

SELECT *
FROM cluster_capacity_report;

SELECT
    pod_name,
    status,
    cpu_request_millicores,
    cpu_limit_millicores,
    actual_cpu_millicores,
    memory_request_mib,
    memory_limit_mib,
    actual_memory_mib
FROM pods
ORDER BY pod_name;

-- ============================================================
-- 26. RESOURCE LIMIT VALIDATION
-- ============================================================

SELECT
    pod_name,

    actual_cpu_millicores > cpu_limit_millicores
        AS cpu_limit_exceeded,

    actual_memory_mib > memory_limit_mib
        AS memory_limit_exceeded,

    CASE
        WHEN actual_memory_mib > memory_limit_mib
            THEN 'OOM RISK'
        WHEN actual_cpu_millicores > cpu_limit_millicores
            THEN 'CPU THROTTLING RISK'
        ELSE 'WITHIN LIMITS'
    END AS resource_condition

FROM pods;

-- ============================================================
-- 27. AGGREGATION AND UTILIZATION REPORTING
-- ============================================================

SELECT
    d.deployment_name,

    ROUND(AVG(m.average_cpu_utilization), 2)
        AS average_cpu_utilization,

    ROUND(AVG(m.average_memory_utilization), 2)
        AS average_memory_utilization,

    MAX(m.active_replicas) AS observed_replicas,

    COUNT(m.metric_id) AS metric_samples

FROM deployments d

LEFT JOIN metrics_snapshots m
    ON m.deployment_id = d.deployment_id

GROUP BY d.deployment_id, d.deployment_name;

-- ============================================================
-- 28. NODE RESOURCE ALLOCATION
-- ============================================================

SELECT
    n.node_name,

    n.cpu_allocatable_millicores,

    COALESCE(SUM(p.cpu_request_millicores)
        FILTER (WHERE p.status IN ('RUNNING', 'PENDING')), 0)
        AS allocated_cpu,

    n.memory_allocatable_mib,

    COALESCE(SUM(p.memory_request_mib)
        FILTER (WHERE p.status IN ('RUNNING', 'PENDING')), 0)
        AS allocated_memory

FROM nodes n

LEFT JOIN pods p
    ON p.node_id = n.node_id

GROUP BY n.node_id, n.node_name;

-- ============================================================
-- 29. SCALING EVENT HISTORY
-- ============================================================

SELECT
    event_id,
    scaling_category,
    event_status,
    previous_value,
    desired_value,
    reason,
    created_at
FROM scaling_events
ORDER BY created_at DESC;

-- ============================================================
-- 30. HPA ELIGIBILITY EVALUATION
-- ============================================================

SELECT
    d.deployment_name,
    h.minimum_replicas,
    h.maximum_replicas,
    m.active_replicas,

    calculate_hpa_replicas(d.deployment_id)
        AS recommended_replicas,

    CASE
        WHEN calculate_hpa_replicas(d.deployment_id)
            > m.active_replicas
            THEN 'SCALE_UP'

        WHEN calculate_hpa_replicas(d.deployment_id)
            < m.active_replicas
            THEN 'SCALE_DOWN'

        ELSE 'NO_CHANGE'
    END AS scaling_action

FROM deployments d

JOIN hpa_policies h
    ON h.deployment_id = d.deployment_id

JOIN LATERAL (
    SELECT *
    FROM metrics_snapshots
    WHERE deployment_id = d.deployment_id
    ORDER BY metric_time DESC
    LIMIT 1
) m ON TRUE;

-- ============================================================
-- 31. PENDING PODS FOR CLUSTER AUTOSCALER
-- ============================================================

SELECT
    d.deployment_name,
    p.pod_name,
    p.cpu_request_millicores,
    p.memory_request_mib
FROM pods p

JOIN deployments d
    ON d.deployment_id = p.deployment_id

WHERE p.status IN ('PENDING', 'UNSCHEDULABLE')
ORDER BY p.created_at;

-- ============================================================
-- 32. NODE SCALE-DOWN ELIGIBILITY
-- ============================================================

SELECT
    n.node_name,

    COUNT(p.pod_id) AS assigned_pods,

    CASE
        WHEN n.status <> 'READY'
            THEN 'NOT_READY'

        WHEN COUNT(p.pod_id) = 0
            THEN 'EMPTY_NODE_CANDIDATE'

        ELSE 'IN_USE'
    END AS scale_down_condition

FROM nodes n

LEFT JOIN pods p
    ON p.node_id = n.node_id
   AND p.status IN ('RUNNING', 'PENDING')

GROUP BY n.node_id, n.node_name, n.status;

-- ============================================================
-- 33. EXPLICIT INVALID RESOURCE TEST
-- ============================================================

DO $$
BEGIN
    BEGIN
        INSERT INTO pods (
            deployment_id,
            pod_name,
            cpu_request_millicores,
            memory_request_mib,
            cpu_limit_millicores,
            memory_limit_mib
        )
        VALUES (
            1,
            'invalid-resource-pod',
            2000,
            1024,
            1000,
            512
        );

        RAISE EXCEPTION
            'Validation test failed: invalid resources were accepted';

    EXCEPTION
        WHEN check_violation THEN
            RAISE NOTICE
                'Expected validation failure: resource request exceeds limit';
    END;
END;
$$;

-- ============================================================
-- 34. ROLLBACK CAPABILITY
-- ============================================================

-- The HPA changes above are retained.
-- A later operation can use its own savepoint for recovery.
SAVEPOINT before_reporting;

-- Final consistency check.
DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM deployments
        WHERE desired_replicas < minimum_replicas
           OR desired_replicas > maximum_replicas
    ) THEN
        RAISE EXCEPTION 'Deployment replica integrity failure';
    END IF;

    RAISE NOTICE 'Deployment integrity validation passed';
END;
$$;

COMMIT;

-- ============================================================
-- 35. OPERATIONAL QUERY EXAMPLES
-- ============================================================

SET search_path TO k8s_scaling, public;

-- Latest scaling decision per deployment.
SELECT DISTINCT ON (deployment_id)
    deployment_id,
    scaling_category,
    previous_value,
    desired_value,
    event_status,
    created_at
FROM scaling_events
ORDER BY deployment_id, created_at DESC;

-- Resource usage compared with declared limits.
SELECT
    pod_name,
    ROUND(
        100.0 * actual_cpu_millicores
        / NULLIF(cpu_limit_millicores, 0),
        2
    ) AS cpu_limit_percentage,

    ROUND(
        100.0 * actual_memory_mib
        / NULLIF(memory_limit_mib, 0),
        2
    ) AS memory_limit_percentage
FROM pods
ORDER BY pod_name;

-- Deployments without an active HPA.
SELECT
    d.deployment_name,
    d.namespace
FROM deployments d
LEFT JOIN hpa_policies h
    ON h.deployment_id = d.deployment_id
   AND h.enabled = TRUE
WHERE h.hpa_id IS NULL;

-- VPA recommendation history.
SELECT
    d.deployment_name,
    v.observed_cpu_millicores,
    v.recommended_cpu_millicores,
    v.observed_memory_mib,
    v.recommended_memory_mib,
    v.generated_at
FROM vpa_recommendations v
JOIN deployments d
    ON d.deployment_id = v.deployment_id
ORDER BY v.generated_at DESC;
