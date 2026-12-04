/*
 * KUBERNETES MULTI-SERVICE APPLICATION
 * PostgreSQL 15+
 *
 * Relational deployment management model.
 *
 * Includes:
 * - Kubernetes clusters and namespaces
 * - Nodes and container workloads
 * - Deployments and replica management
 * - Pods and resource requests
 * - Services and service endpoints
 * - Persistent volumes and claims
 * - Secret metadata
 * - Ingress routing
 * - Horizontal Pod Autoscaling
 * - Health checks and events
 * - Deployment reconciliation
 * - Scaling policy evaluation
 *
 * Secret values are deliberately not stored in this database.
 * Store actual credentials in Kubernetes Secrets or an external
 * secret-management system.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS k8s_management;

SET search_path TO k8s_management, public;

-- ============================================================
-- ENUM TYPES
-- ============================================================

CREATE TYPE workload_status AS ENUM (
    'Pending',
    'Running',
    'Failed',
    'Terminating'
);

CREATE TYPE service_type AS ENUM (
    'ClusterIP',
    'NodePort',
    'LoadBalancer'
);

CREATE TYPE storage_access_mode AS ENUM (
    'ReadWriteOnce',
    'ReadOnlyMany',
    'ReadWriteMany'
);

CREATE TYPE storage_status AS ENUM (
    'Pending',
    'Bound',
    'Released',
    'Lost'
);

CREATE TYPE check_status AS ENUM (
    'Healthy',
    'Unhealthy',
    'Unknown'
);

-- ============================================================
-- CLUSTER AND NAMESPACE MANAGEMENT
-- ============================================================

CREATE TABLE clusters (
    cluster_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_name VARCHAR(100) NOT NULL UNIQUE,
    kubernetes_version VARCHAR(30) NOT NULL,
    control_plane_endpoint TEXT NOT NULL,
    region VARCHAR(80) NOT NULL,
    environment VARCHAR(30) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_environment
        CHECK (environment IN (
            'development',
            'testing',
            'staging',
            'production'
        ))
);

CREATE TABLE namespaces (
    namespace_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL REFERENCES clusters(cluster_id),
    namespace_name VARCHAR(63) NOT NULL,
    environment VARCHAR(30) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT unique_namespace
        UNIQUE(cluster_id, namespace_name),

    CONSTRAINT valid_namespace_name
        CHECK (
            namespace_name ~
            '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
        )
);

CREATE TABLE cluster_nodes (
    node_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL REFERENCES clusters(cluster_id),
    node_name VARCHAR(100) NOT NULL,
    cpu_capacity_millicores INTEGER NOT NULL,
    memory_capacity_mb INTEGER NOT NULL,
    ready BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT unique_node
        UNIQUE(cluster_id, node_name),

    CONSTRAINT positive_node_capacity
        CHECK (
            cpu_capacity_millicores > 0
            AND memory_capacity_mb > 0
        )
);

-- ============================================================
-- APPLICATION AND CONTAINER MANAGEMENT
-- ============================================================

CREATE TABLE deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    deployment_name VARCHAR(63) NOT NULL,
    image_name TEXT NOT NULL,
    image_tag VARCHAR(100) NOT NULL,
    container_port INTEGER NOT NULL,
    desired_replicas INTEGER NOT NULL DEFAULT 1,
    cpu_request_millicores INTEGER NOT NULL,
    cpu_limit_millicores INTEGER NOT NULL,
    memory_request_mb INTEGER NOT NULL,
    memory_limit_mb INTEGER NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT unique_deployment
        UNIQUE(namespace_id, deployment_name),

    CONSTRAINT valid_deployment_port
        CHECK(container_port BETWEEN 1 AND 65535),

    CONSTRAINT valid_replica_count
        CHECK(desired_replicas >= 1),

    CONSTRAINT valid_deployment_resources
        CHECK (
            cpu_request_millicores > 0
            AND cpu_limit_millicores >= cpu_request_millicores
            AND memory_request_mb > 0
            AND memory_limit_mb >= memory_request_mb
        ),

    CONSTRAINT nonempty_image
        CHECK (
            length(trim(image_name)) > 0
            AND length(trim(image_tag)) > 0
        )
);

CREATE TABLE pods (
    pod_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    deployment_id BIGINT NOT NULL REFERENCES deployments(deployment_id),
    node_id BIGINT REFERENCES cluster_nodes(node_id),
    pod_name VARCHAR(100) NOT NULL UNIQUE,
    status workload_status NOT NULL DEFAULT 'Pending',
    ready BOOLEAN NOT NULL DEFAULT FALSE,
    restart_count INTEGER NOT NULL DEFAULT 0,
    cpu_usage_millicores INTEGER NOT NULL DEFAULT 0,
    memory_usage_mb INTEGER NOT NULL DEFAULT 0,
    started_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_pod_metrics
        CHECK (
            restart_count >= 0
            AND cpu_usage_millicores >= 0
            AND memory_usage_mb >= 0
        ),

    CONSTRAINT ready_pod_must_run
        CHECK (
            ready = FALSE OR status = 'Running'
        )
);

CREATE INDEX idx_pods_deployment_status
    ON pods(deployment_id, status);

CREATE INDEX idx_pods_ready
    ON pods(deployment_id)
    WHERE ready = TRUE;

-- ============================================================
-- SERVICE DISCOVERY
-- ============================================================

CREATE TABLE services (
    service_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    deployment_id BIGINT NOT NULL REFERENCES deployments(deployment_id),
    service_name VARCHAR(63) NOT NULL,
    service_kind service_type NOT NULL DEFAULT 'ClusterIP',
    service_port INTEGER NOT NULL,
    target_port INTEGER NOT NULL,
    cluster_ip INET,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT unique_service
        UNIQUE(namespace_id, service_name),

    CONSTRAINT valid_service_ports
        CHECK (
            service_port BETWEEN 1 AND 65535
            AND target_port BETWEEN 1 AND 65535
        ),

    CONSTRAINT valid_cluster_ip
        CHECK (
            cluster_ip IS NULL
            OR family(cluster_ip) IN (4, 6)
        )
);

CREATE INDEX idx_services_deployment
    ON services(deployment_id);

-- ============================================================
-- PERSISTENT STORAGE
-- ============================================================

CREATE TABLE persistent_volumes (
    volume_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL REFERENCES clusters(cluster_id),
    volume_name VARCHAR(100) NOT NULL,
    capacity_gb INTEGER NOT NULL,
    storage_class VARCHAR(100) NOT NULL,
    access_mode storage_access_mode NOT NULL,
    status storage_status NOT NULL DEFAULT 'Pending',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT unique_volume
        UNIQUE(cluster_id, volume_name),

    CONSTRAINT valid_volume_capacity
        CHECK(capacity_gb > 0)
);

CREATE TABLE persistent_volume_claims (
    claim_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    deployment_id BIGINT REFERENCES deployments(deployment_id),
    volume_id BIGINT REFERENCES persistent_volumes(volume_id),
    claim_name VARCHAR(100) NOT NULL,
    requested_capacity_gb INTEGER NOT NULL,
    access_mode storage_access_mode NOT NULL,
    status storage_status NOT NULL DEFAULT 'Pending',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT unique_claim
        UNIQUE(namespace_id, claim_name),

    CONSTRAINT valid_claim_capacity
        CHECK(requested_capacity_gb > 0)
);

-- ============================================================
-- SECRET METADATA
-- ============================================================

CREATE TABLE secret_metadata (
    secret_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    secret_name VARCHAR(100) NOT NULL,
    secret_type VARCHAR(60) NOT NULL DEFAULT 'Opaque',
    external_reference TEXT,
    rotation_required BOOLEAN NOT NULL DEFAULT TRUE,
    last_rotated_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT unique_secret
        UNIQUE(namespace_id, secret_name)
);

CREATE TABLE secret_key_metadata (
    key_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    secret_id BIGINT NOT NULL
        REFERENCES secret_metadata(secret_id)
        ON DELETE CASCADE,
    key_name VARCHAR(100) NOT NULL,

    CONSTRAINT unique_secret_key
        UNIQUE(secret_id, key_name)
);

-- No credential values are stored in these tables.

-- ============================================================
-- INGRESS MANAGEMENT
-- ============================================================

CREATE TABLE ingress_rules (
    ingress_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    service_id BIGINT NOT NULL REFERENCES services(service_id),
    hostname VARCHAR(253) NOT NULL,
    path VARCHAR(500) NOT NULL DEFAULT '/',
    tls_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT unique_ingress_route
        UNIQUE(namespace_id, hostname, path),

    CONSTRAINT valid_ingress_path
        CHECK(path LIKE '/%'),

    CONSTRAINT valid_hostname
        CHECK(
            hostname ~
            '^[a-zA-Z0-9]([a-zA-Z0-9.-]*[a-zA-Z0-9])?$'
        )
);

CREATE INDEX idx_ingress_hostname
    ON ingress_rules(hostname);

-- ============================================================
-- HORIZONTAL POD AUTOSCALING
-- ============================================================

CREATE TABLE horizontal_pod_autoscalers (
    hpa_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    deployment_id BIGINT NOT NULL UNIQUE
        REFERENCES deployments(deployment_id),
    minimum_replicas INTEGER NOT NULL,
    maximum_replicas INTEGER NOT NULL,
    target_cpu_percent INTEGER NOT NULL,
    stabilization_seconds INTEGER NOT NULL DEFAULT 60,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_hpa_replica_range
        CHECK(
            minimum_replicas >= 1
            AND maximum_replicas >= minimum_replicas
        ),

    CONSTRAINT valid_hpa_cpu
        CHECK(target_cpu_percent BETWEEN 1 AND 100),

    CONSTRAINT valid_stabilization
        CHECK(stabilization_seconds >= 0)
);

CREATE TABLE scaling_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    hpa_id BIGINT NOT NULL REFERENCES horizontal_pod_autoscalers(hpa_id),
    observed_cpu_percent NUMERIC(8,2) NOT NULL,
    previous_replicas INTEGER NOT NULL,
    desired_replicas INTEGER NOT NULL,
    event_time TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_scaling_metrics
        CHECK(
            observed_cpu_percent >= 0
            AND previous_replicas >= 1
            AND desired_replicas >= 1
        )
);

-- ============================================================
-- HEALTH CHECKS AND AUDIT EVENTS
-- ============================================================

CREATE TABLE health_checks (
    check_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    deployment_id BIGINT NOT NULL REFERENCES deployments(deployment_id),
    check_name VARCHAR(100) NOT NULL,
    check_status check_status NOT NULL,
    response_time_ms INTEGER NOT NULL DEFAULT 0,
    checked_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_response_time
        CHECK(response_time_ms >= 0)
);

CREATE INDEX idx_health_checks_recent
    ON health_checks(deployment_id, checked_at DESC);

CREATE TABLE cluster_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT REFERENCES namespaces(namespace_id),
    deployment_id BIGINT REFERENCES deployments(deployment_id),
    event_type VARCHAR(100) NOT NULL,
    event_message TEXT NOT NULL,
    severity VARCHAR(20) NOT NULL DEFAULT 'INFO',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_event_severity
        CHECK(severity IN ('INFO', 'WARNING', 'ERROR', 'CRITICAL'))
);

CREATE INDEX idx_cluster_events_recent
    ON cluster_events(created_at DESC);

-- ============================================================
-- TRIGGERS AND INTEGRITY ENFORCEMENT
-- ============================================================

CREATE OR REPLACE FUNCTION update_modified_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$;

CREATE TRIGGER deployment_updated_at
BEFORE UPDATE ON deployments
FOR EACH ROW
EXECUTE FUNCTION update_modified_timestamp();


-- Verify service and deployment belong to the same namespace.
CREATE OR REPLACE FUNCTION validate_service_namespace()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    deployment_namespace BIGINT;
BEGIN
    SELECT namespace_id
    INTO deployment_namespace
    FROM deployments
    WHERE deployment_id = NEW.deployment_id;

    IF deployment_namespace IS NULL THEN
        RAISE EXCEPTION 'Deployment does not exist';
    END IF;

    IF deployment_namespace <> NEW.namespace_id THEN
        RAISE EXCEPTION
            'Service and deployment must belong to the same namespace';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER service_namespace_validation
BEFORE INSERT OR UPDATE ON services
FOR EACH ROW
EXECUTE FUNCTION validate_service_namespace();


-- Prevent a persistent claim from referencing a volume that is too small
-- or has a conflicting access mode.
CREATE OR REPLACE FUNCTION validate_volume_binding()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    volume_capacity INTEGER;
    volume_mode storage_access_mode;
BEGIN
    IF NEW.volume_id IS NULL THEN
        RETURN NEW;
    END IF;

    SELECT capacity_gb, access_mode
    INTO volume_capacity, volume_mode
    FROM persistent_volumes
    WHERE volume_id = NEW.volume_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Persistent volume does not exist';
    END IF;

    IF volume_capacity < NEW.requested_capacity_gb THEN
        RAISE EXCEPTION 'Volume capacity is insufficient';
    END IF;

    IF volume_mode <> NEW.access_mode THEN
        RAISE EXCEPTION 'Volume access mode mismatch';
    END IF;

    IF NEW.namespace_id <> (
        SELECT namespace_id
        FROM deployments
        WHERE deployment_id = NEW.deployment_id
    ) AND NEW.deployment_id IS NOT NULL THEN
        RAISE EXCEPTION
            'Claim and deployment must belong to the same namespace';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER volume_binding_validation
BEFORE INSERT OR UPDATE ON persistent_volume_claims
FOR EACH ROW
EXECUTE FUNCTION validate_volume_binding();


-- ============================================================
-- DEPLOYMENT AND SCALING FUNCTIONS
-- ============================================================

CREATE OR REPLACE FUNCTION calculate_desired_replicas(
    p_current INTEGER,
    p_observed_cpu NUMERIC,
    p_target_cpu INTEGER,
    p_minimum INTEGER,
    p_maximum INTEGER
)
RETURNS INTEGER
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    calculated INTEGER;
BEGIN
    IF p_current < 1
       OR p_observed_cpu < 0
       OR p_target_cpu NOT BETWEEN 1 AND 100
       OR p_minimum < 1
       OR p_maximum < p_minimum THEN
        RAISE EXCEPTION 'Invalid autoscaling parameters';
    END IF;

    calculated := CEIL(
        p_current::NUMERIC * p_observed_cpu / p_target_cpu
    );

    RETURN GREATEST(
        p_minimum,
        LEAST(p_maximum, calculated)
    );
END;
$$;


-- Record a scaling decision without directly modifying Kubernetes.
-- A deployment controller must apply the resulting desired replica count.
CREATE OR REPLACE PROCEDURE evaluate_autoscaling(
    p_hpa_id BIGINT,
    p_observed_cpu NUMERIC
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_deployment_id BIGINT;
    v_current INTEGER;
    v_minimum INTEGER;
    v_maximum INTEGER;
    v_target INTEGER;
    v_desired INTEGER;
BEGIN
    SELECT
        h.deployment_id,
        d.desired_replicas,
        h.minimum_replicas,
        h.maximum_replicas,
        h.target_cpu_percent
    INTO
        v_deployment_id,
        v_current,
        v_minimum,
        v_maximum,
        v_target
    FROM horizontal_pod_autoscalers h
    JOIN deployments d
        ON d.deployment_id = h.deployment_id
    WHERE h.hpa_id = p_hpa_id
    FOR UPDATE OF d;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Autoscaler does not exist';
    END IF;

    v_desired := calculate_desired_replicas(
        v_current,
        p_observed_cpu,
        v_target,
        v_minimum,
        v_maximum
    );

    INSERT INTO scaling_events (
        hpa_id,
        observed_cpu_percent,
        previous_replicas,
        desired_replicas
    )
    VALUES (
        p_hpa_id,
        p_observed_cpu,
        v_current,
        v_desired
    );

    UPDATE deployments
    SET desired_replicas = v_desired
    WHERE deployment_id = v_deployment_id;

    INSERT INTO cluster_events (
        deployment_id,
        event_type,
        event_message,
        severity
    )
    VALUES (
        v_deployment_id,
        'ScalingDecision',
        format(
            'Replicas changed from %s to %s',
            v_current,
            v_desired
        ),
        'INFO'
    );
END;
$$;


-- ============================================================
-- RECONCILIATION VIEW
-- ============================================================

CREATE OR REPLACE VIEW deployment_health AS
SELECT
    d.deployment_id,
    d.deployment_name,
    d.desired_replicas,
    COUNT(p.pod_id) FILTER (
        WHERE p.status = 'Running'
    ) AS running_replicas,
    COUNT(p.pod_id) FILTER (
        WHERE p.ready = TRUE
    ) AS ready_replicas,
    COUNT(p.pod_id) FILTER (
        WHERE p.status = 'Failed'
    ) AS failed_replicas,
    GREATEST(
        d.desired_replicas -
        COUNT(p.pod_id) FILTER (
            WHERE p.status = 'Running' AND p.ready = TRUE
        ),
        0
    ) AS missing_ready_replicas
FROM deployments d
LEFT JOIN pods p
    ON p.deployment_id = d.deployment_id
GROUP BY
    d.deployment_id,
    d.deployment_name,
    d.desired_replicas;


-- ============================================================
-- SAMPLE INFRASTRUCTURE
-- ============================================================

INSERT INTO clusters (
    cluster_name,
    kubernetes_version,
    control_plane_endpoint,
    region,
    environment
)
VALUES (
    'production-cluster',
    '1.32',
    'https://kubernetes.example.internal',
    'ap-south-1',
    'production'
);

INSERT INTO namespaces (
    cluster_id,
    namespace_name,
    environment
)
VALUES (
    1,
    'production',
    'production'
);

INSERT INTO cluster_nodes (
    cluster_id,
    node_name,
    cpu_capacity_millicores,
    memory_capacity_mb
)
VALUES
    (1, 'worker-01', 4000, 8192),
    (1, 'worker-02', 4000, 8192),
    (1, 'worker-03', 4000, 8192);

-- ============================================================
-- SAMPLE DEPLOYMENTS
-- ============================================================

INSERT INTO deployments (
    namespace_id,
    deployment_name,
    image_name,
    image_tag,
    container_port,
    desired_replicas,
    cpu_request_millicores,
    cpu_limit_millicores,
    memory_request_mb,
    memory_limit_mb
)
VALUES
    (
        1, 'frontend', 'nginx', '1.27',
        80, 2, 100, 200, 128, 256
    ),
    (
        1, 'api', 'node', '22-alpine',
        3000, 3, 250, 500, 256, 512
    ),
    (
        1, 'database', 'postgres', '17',
        5432, 1, 500, 1000, 1024, 2048
    ),
    (
        1, 'cache', 'redis', '7.4',
        6379, 1, 100, 200, 128, 256
    );

-- ============================================================
-- SAMPLE PODS
-- ============================================================

INSERT INTO pods (
    deployment_id,
    node_id,
    pod_name,
    status,
    ready,
    cpu_usage_millicores,
    memory_usage_mb
)
VALUES
    (1, 1, 'frontend-1', 'Running', TRUE, 30, 90),
    (1, 2, 'frontend-2', 'Running', TRUE, 40, 100),

    (2, 1, 'api-1', 'Running', TRUE, 180, 220),
    (2, 2, 'api-2', 'Running', TRUE, 200, 230),
    (2, 3, 'api-3', 'Running', TRUE, 210, 240),

    (3, 1, 'database-1', 'Running', TRUE, 300, 900),

    (4, 2, 'cache-1', 'Running', TRUE, 50, 80);

-- ============================================================
-- SAMPLE SERVICES
-- ============================================================

INSERT INTO services (
    namespace_id,
    deployment_id,
    service_name,
    service_kind,
    service_port,
    target_port
)
VALUES
    (1, 1, 'frontend-service', 'ClusterIP', 80, 80),
    (1, 2, 'api-service', 'ClusterIP', 80, 3000),
    (1, 3, 'database-service', 'ClusterIP', 5432, 5432),
    (1, 4, 'cache-service', 'ClusterIP', 6379, 6379);

-- ============================================================
-- SAMPLE STORAGE
-- ============================================================

INSERT INTO persistent_volumes (
    cluster_id,
    volume_name,
    capacity_gb,
    storage_class,
    access_mode,
    status
)
VALUES (
    1,
    'postgres-volume-01',
    50,
    'standard',
    'ReadWriteOnce',
    'Bound'
);

INSERT INTO persistent_volume_claims (
    namespace_id,
    deployment_id,
    volume_id,
    claim_name,
    requested_capacity_gb,
    access_mode,
    status
)
VALUES (
    1,
    3,
    1,
    'postgres-data',
    20,
    'ReadWriteOnce',
    'Bound'
);

-- Demonstrate an unbound claim awaiting provisioning.
INSERT INTO persistent_volume_claims (
    namespace_id,
    deployment_id,
    claim_name,
    requested_capacity_gb,
    access_mode,
    status
)
VALUES (
    1,
    2,
    'api-shared-storage',
    5,
    'ReadWriteMany',
    'Pending'
);

-- ============================================================
-- SAMPLE SECRET METADATA
-- ============================================================

INSERT INTO secret_metadata (
    namespace_id,
    secret_name,
    secret_type,
    external_reference
)
VALUES (
    1,
    'database-credentials',
    'Opaque',
    'secret-manager/production/database'
);

INSERT INTO secret_key_metadata (
    secret_id,
    key_name
)
VALUES
    (1, 'username'),
    (1, 'password');

-- ============================================================
-- SAMPLE INGRESS
-- ============================================================

INSERT INTO ingress_rules (
    namespace_id,
    service_id,
    hostname,
    path,
    tls_enabled
)
VALUES
    (1, 1, 'app.example.com', '/', TRUE),
    (1, 2, 'app.example.com', '/api', TRUE);

-- ============================================================
-- SAMPLE AUTOSCALER
-- ============================================================

INSERT INTO horizontal_pod_autoscalers (
    deployment_id,
    minimum_replicas,
    maximum_replicas,
    target_cpu_percent,
    stabilization_seconds
)
VALUES (
    2,
    2,
    10,
    70,
    60
);

-- ============================================================
-- SAMPLE HEALTH CHECKS
-- ============================================================

INSERT INTO health_checks (
    deployment_id,
    check_name,
    check_status,
    response_time_ms
)
VALUES
    (1, 'http-readiness', 'Healthy', 20),
    (2, 'api-readiness', 'Healthy', 45),
    (2, 'database-connectivity', 'Healthy', 30),
    (3, 'postgres-readiness', 'Healthy', 60),
    (4, 'redis-readiness', 'Healthy', 12);

-- ============================================================
-- SAMPLE EVENTS
-- ============================================================

INSERT INTO cluster_events (
    namespace_id,
    deployment_id,
    event_type,
    event_message,
    severity
)
VALUES
    (1, 1, 'DeploymentCreated', 'Frontend deployment created.', 'INFO'),
    (1, 2, 'DeploymentCreated', 'API deployment created.', 'INFO'),
    (1, 3, 'StorageBound', 'PostgreSQL storage claim bound.', 'INFO'),
    (1, 2, 'ScalingObserved', 'API workload reached elevated CPU.', 'WARNING');

COMMIT;

-- ============================================================
-- RETRIEVAL QUERIES
-- ============================================================

-- Deployment inventory.
SELECT
    d.deployment_name,
    d.image_name,
    d.image_tag,
    d.desired_replicas,
    d.cpu_request_millicores,
    d.memory_request_mb
FROM deployments d
ORDER BY d.deployment_name;

-- Services and target workloads.
SELECT
    s.service_name,
    s.service_kind,
    s.service_port,
    s.target_port,
    d.deployment_name
FROM services s
JOIN deployments d
    ON d.deployment_id = s.deployment_id
ORDER BY s.service_name;

-- Ingress routes.
SELECT
    i.hostname,
    i.path,
    s.service_name,
    i.tls_enabled
FROM ingress_rules i
JOIN services s
    ON s.service_id = i.service_id
ORDER BY i.hostname, i.path;

-- ============================================================
-- VALIDATION QUERIES
-- ============================================================

-- Find workloads whose resource requests are invalid.
SELECT deployment_name
FROM deployments
WHERE cpu_request_millicores > cpu_limit_millicores
   OR memory_request_mb > memory_limit_mb;

-- Find pods that are not ready.
SELECT
    pod_name,
    status,
    restart_count
FROM pods
WHERE ready = FALSE OR status <> 'Running';

-- Find storage claims that have not been bound.
SELECT
    claim_name,
    requested_capacity_gb,
    status
FROM persistent_volume_claims
WHERE status <> 'Bound';

-- ============================================================
-- AGGREGATION AND REPORTING
-- ============================================================

-- Actual workload state against desired replicas.
SELECT *
FROM deployment_health
ORDER BY deployment_name;

-- Total requested resources per namespace.
SELECT
    n.namespace_name,
    SUM(
        d.cpu_request_millicores * d.desired_replicas
    ) AS total_requested_cpu_millicores,
    SUM(
        d.memory_request_mb * d.desired_replicas
    ) AS total_requested_memory_mb
FROM deployments d
JOIN namespaces n
    ON n.namespace_id = d.namespace_id
GROUP BY n.namespace_name;

-- Node capacity.
SELECT
    node_name,
    cpu_capacity_millicores,
    memory_capacity_mb,
    ready
FROM cluster_nodes
ORDER BY node_name;

-- Recent health status.
SELECT
    d.deployment_name,
    h.check_name,
    h.check_status,
    h.response_time_ms,
    h.checked_at
FROM health_checks h
JOIN deployments d
    ON d.deployment_id = h.deployment_id
ORDER BY h.checked_at DESC;

-- ============================================================
-- COMMON TABLE EXPRESSION: READY SERVICE ENDPOINTS
-- ============================================================

WITH ready_endpoints AS (
    SELECT
        s.service_name,
        p.pod_name,
        p.node_id
    FROM services s
    JOIN pods p
        ON p.deployment_id = s.deployment_id
    WHERE p.ready = TRUE
      AND p.status = 'Running'
)
SELECT
    service_name,
    COUNT(*) AS endpoint_count,
    ARRAY_AGG(pod_name ORDER BY pod_name) AS endpoints
FROM ready_endpoints
GROUP BY service_name
ORDER BY service_name;

-- ============================================================
-- AUTOSCALING WORKFLOW
-- ============================================================

-- Record a scaling decision and update the desired replica count.
BEGIN;

CALL evaluate_autoscaling(1, 140.00);

COMMIT;

-- Review the scaling history.
SELECT
    d.deployment_name,
    e.observed_cpu_percent,
    e.previous_replicas,
    e.desired_replicas,
    e.event_time
FROM scaling_events e
JOIN horizontal_pod_autoscalers h
    ON h.hpa_id = e.hpa_id
JOIN deployments d
    ON d.deployment_id = h.deployment_id
ORDER BY e.event_time DESC;

-- ============================================================
-- RECONCILIATION QUERY
-- ============================================================

-- The database records desired state and observed state.
-- This query identifies missing ready replicas. A Kubernetes
-- controller remains responsible for creating or replacing pods.

SELECT
    deployment_name,
    desired_replicas,
    ready_replicas,
    missing_ready_replicas
FROM deployment_health
WHERE missing_ready_replicas > 0;

-- ============================================================
-- POLICY AND FAILURE ANALYSIS
-- ============================================================

-- Deployments with unhealthy checks.
SELECT
    d.deployment_name,
    COUNT(*) AS unhealthy_checks
FROM health_checks h
JOIN deployments d
    ON d.deployment_id = h.deployment_id
WHERE h.check_status = 'Unhealthy'
GROUP BY d.deployment_name;

-- Restart analysis.
SELECT
    d.deployment_name,
    SUM(p.restart_count) AS total_restarts,
    MAX(p.restart_count) AS highest_pod_restarts
FROM deployments d
JOIN pods p
    ON p.deployment_id = d.deployment_id
GROUP BY d.deployment_name
ORDER BY total_restarts DESC;

-- Secret metadata inventory without exposing credential values.
SELECT
    s.secret_name,
    s.secret_type,
    s.external_reference,
    s.rotation_required,
    COUNT(k.key_id) AS registered_keys
FROM secret_metadata s
LEFT JOIN secret_key_metadata k
    ON k.secret_id = s.secret_id
GROUP BY
    s.secret_id,
    s.secret_name,
    s.secret_type,
    s.external_reference,
    s.rotation_required;

-- ============================================================
-- TRANSACTIONAL FAILURE EXAMPLE
-- ============================================================

-- The following block demonstrates rollback when a proposed
-- scaling decision cannot be applied.
DO $$
BEGIN
    BEGIN
        UPDATE deployments
        SET desired_replicas = 0
        WHERE deployment_name = 'api';

        IF EXISTS (
            SELECT 1
            FROM deployments
            WHERE deployment_name = 'api'
              AND desired_replicas < 1
        ) THEN
            RAISE EXCEPTION
                'A deployment cannot have zero desired replicas';
        END IF;

    EXCEPTION
        WHEN OTHERS THEN
            RAISE NOTICE
                'Invalid scaling operation rolled back: %',
                SQLERRM;
    END;
END;
$$;

-- Verify the valid deployment configuration remains intact.
SELECT
    deployment_name,
    desired_replicas
FROM deployments
ORDER BY deployment_name;

-- ============================================================
-- FINAL APPLICATION INVENTORY
-- ============================================================

SELECT
    c.cluster_name,
    n.namespace_name,
    d.deployment_name,
    d.image_name || ':' || d.image_tag AS container_image,
    d.desired_replicas,
    COALESCE(h.ready_replicas, 0) AS ready_replicas,
    COALESCE(h.failed_replicas, 0) AS failed_replicas
FROM deployments d
JOIN namespaces n
    ON n.namespace_id = d.namespace_id
JOIN clusters c
    ON c.cluster_id = n.cluster_id
LEFT JOIN deployment_health h
    ON h.deployment_id = d.deployment_id
ORDER BY d.deployment_name;
