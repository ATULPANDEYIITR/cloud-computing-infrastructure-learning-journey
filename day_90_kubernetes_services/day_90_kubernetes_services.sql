/*
 * Kubernetes Services relational networking model.
 * PostgreSQL 14+
 *
 * Models:
 * Clusters, namespaces, nodes, Pods, labels, Services,
 * Service ports, endpoints, DNS records, network policies
 * and Service connectivity.
 *
 * All sample data is synthetic.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS kubernetes_lab;

SET search_path TO kubernetes_lab, public;

-- ============================================================
-- 1. DOMAIN TYPES
-- ============================================================

CREATE TYPE service_type AS ENUM (
    'ClusterIP',
    'NodePort',
    'LoadBalancer'
);

CREATE TYPE service_state AS ENUM (
    'Pending',
    'Active',
    'Failed'
);

CREATE TYPE pod_state AS ENUM (
    'Pending',
    'Running',
    'Failed',
    'Succeeded'
);

CREATE TYPE network_protocol AS ENUM (
    'TCP',
    'UDP',
    'SCTP'
);

CREATE TYPE endpoint_condition AS ENUM (
    'Ready',
    'NotReady',
    'Terminating'
);

-- ============================================================
-- 2. CLUSTER AND NAMESPACE MANAGEMENT
-- ============================================================

CREATE TABLE clusters (
    cluster_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_name VARCHAR(63) NOT NULL UNIQUE,
    cluster_domain VARCHAR(253) NOT NULL DEFAULT 'cluster.local',
    service_cidr CIDR NOT NULL,
    pod_cidr CIDR NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CHECK (family(service_cidr) = 4),
    CHECK (family(pod_cidr) = 4),
    CHECK (service_cidr <> pod_cidr)
);

CREATE TABLE namespaces (
    namespace_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id) ON DELETE CASCADE,
    namespace_name VARCHAR(63) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (cluster_id, namespace_name)
);

CREATE TABLE nodes (
    node_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id) ON DELETE CASCADE,
    node_name VARCHAR(63) NOT NULL,
    node_ip INET NOT NULL,
    ready BOOLEAN NOT NULL DEFAULT TRUE,
    schedulable BOOLEAN NOT NULL DEFAULT TRUE,

    UNIQUE (cluster_id, node_name),
    UNIQUE (cluster_id, node_ip),

    CHECK (family(node_ip) = 4)
);

-- ============================================================
-- 3. PODS AND LABELS
-- ============================================================

CREATE TABLE pods (
    pod_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id) ON DELETE CASCADE,
    node_id BIGINT
        REFERENCES nodes(node_id) ON DELETE SET NULL,
    pod_name VARCHAR(63) NOT NULL,
    pod_ip INET NOT NULL UNIQUE,
    state pod_state NOT NULL DEFAULT 'Pending',
    ready BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (namespace_id, pod_name),

    CHECK (family(pod_ip) = 4),
    CHECK (NOT ready OR state = 'Running')
);

CREATE TABLE pod_labels (
    pod_id BIGINT NOT NULL
        REFERENCES pods(pod_id) ON DELETE CASCADE,
    label_key VARCHAR(253) NOT NULL,
    label_value VARCHAR(253) NOT NULL,

    PRIMARY KEY (pod_id, label_key),

    CHECK (length(label_key) > 0)
);

CREATE INDEX idx_pods_namespace_state
    ON pods(namespace_id, state, ready);

CREATE INDEX idx_pods_node
    ON pods(node_id);

CREATE INDEX idx_pod_labels_lookup
    ON pod_labels(label_key, label_value, pod_id);

-- ============================================================
-- 4. SERVICES AND SERVICE PORTS
-- ============================================================

CREATE TABLE services (
    service_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id) ON DELETE CASCADE,
    service_name VARCHAR(63) NOT NULL,
    service_type service_type NOT NULL,
    cluster_ip INET NOT NULL,
    external_ip INET,
    state service_state NOT NULL DEFAULT 'Pending',
    selector JSONB NOT NULL,
    session_affinity VARCHAR(20) NOT NULL DEFAULT 'None',
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (namespace_id, service_name),
    UNIQUE (cluster_ip),

    CHECK (family(cluster_ip) = 4),
    CHECK (
        external_ip IS NULL OR family(external_ip) = 4
    ),
    CHECK (jsonb_typeof(selector) = 'object'),
    CHECK (selector <> '{}'::jsonb),
    CHECK (session_affinity IN ('None', 'ClientIP')),
    CHECK (
        (service_type = 'LoadBalancer' AND external_ip IS NOT NULL)
        OR
        (service_type <> 'LoadBalancer' AND external_ip IS NULL)
    )
);

CREATE UNIQUE INDEX idx_services_external_ip
    ON services(external_ip)
    WHERE external_ip IS NOT NULL;

CREATE INDEX idx_services_namespace_type
    ON services(namespace_id, service_type);

CREATE TABLE service_ports (
    service_port_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    service_id BIGINT NOT NULL
        REFERENCES services(service_id) ON DELETE CASCADE,
    port_name VARCHAR(63) NOT NULL,
    protocol network_protocol NOT NULL DEFAULT 'TCP',
    service_port INTEGER NOT NULL,
    target_port INTEGER NOT NULL,
    node_port INTEGER,

    UNIQUE (service_id, port_name),
    UNIQUE (service_id, service_port, protocol),

    CHECK (service_port BETWEEN 1 AND 65535),
    CHECK (target_port BETWEEN 1 AND 65535),
    CHECK (
        node_port IS NULL OR
        node_port BETWEEN 30000 AND 32767
    )
);

CREATE UNIQUE INDEX idx_service_node_port
    ON service_ports(node_port, protocol)
    WHERE node_port IS NOT NULL;

CREATE INDEX idx_service_ports_service
    ON service_ports(service_id);

-- ============================================================
-- 5. SERVICE SELECTORS
-- ============================================================

CREATE TABLE service_selectors (
    selector_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    service_id BIGINT NOT NULL
        REFERENCES services(service_id) ON DELETE CASCADE,
    label_key VARCHAR(253) NOT NULL,
    label_value VARCHAR(253) NOT NULL,

    UNIQUE (service_id, label_key)
);

CREATE INDEX idx_service_selector_lookup
    ON service_selectors(label_key, label_value, service_id);

-- ============================================================
-- 6. ENDPOINT MANAGEMENT
-- ============================================================

CREATE TABLE service_endpoints (
    endpoint_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    service_id BIGINT NOT NULL
        REFERENCES services(service_id) ON DELETE CASCADE,
    pod_id BIGINT NOT NULL
        REFERENCES pods(pod_id) ON DELETE CASCADE,
    condition endpoint_condition NOT NULL DEFAULT 'NotReady',
    last_updated TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (service_id, pod_id)
);

CREATE INDEX idx_endpoints_ready
    ON service_endpoints(service_id, condition);

-- ============================================================
-- 7. DNS SERVICE DISCOVERY
-- ============================================================

CREATE TABLE dns_records (
    dns_record_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    service_id BIGINT NOT NULL
        REFERENCES services(service_id) ON DELETE CASCADE,
    hostname VARCHAR(253) NOT NULL,
    record_type VARCHAR(5) NOT NULL DEFAULT 'A',
    record_value INET NOT NULL,
    ttl_seconds INTEGER NOT NULL DEFAULT 30,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (hostname, record_type),

    CHECK (record_type IN ('A', 'AAAA')),
    CHECK (ttl_seconds BETWEEN 1 AND 86400)
);

CREATE INDEX idx_dns_hostname
    ON dns_records(hostname);

-- ============================================================
-- 8. NETWORK POLICIES
-- ============================================================

CREATE TABLE network_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id) ON DELETE CASCADE,
    policy_name VARCHAR(63) NOT NULL,
    policy_type VARCHAR(10) NOT NULL,
    pod_selector JSONB NOT NULL,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    UNIQUE (namespace_id, policy_name),

    CHECK (policy_type IN ('Ingress', 'Egress')),
    CHECK (jsonb_typeof(pod_selector) = 'object')
);

CREATE TABLE network_policy_rules (
    rule_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    policy_id BIGINT NOT NULL
        REFERENCES network_policies(policy_id) ON DELETE CASCADE,
    protocol network_protocol NOT NULL DEFAULT 'TCP',
    port INTEGER NOT NULL,
    peer_namespace_id BIGINT
        REFERENCES namespaces(namespace_id) ON DELETE SET NULL,

    CHECK (port BETWEEN 1 AND 65535)
);

-- ============================================================
-- 9. VALIDATION TRIGGERS
-- ============================================================

CREATE OR REPLACE FUNCTION validate_service_type_ports()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    current_type service_type;
BEGIN
    SELECT service_type
    INTO current_type
    FROM services
    WHERE service_id = NEW.service_id;

    IF current_type IS NULL THEN
        RAISE EXCEPTION 'Referenced Service does not exist';
    END IF;

    IF current_type = 'ClusterIP'
       AND NEW.node_port IS NOT NULL THEN
        RAISE EXCEPTION
            'ClusterIP Services cannot declare NodePorts';
    END IF;

    IF current_type IN ('NodePort', 'LoadBalancer')
       AND NEW.node_port IS NULL THEN
        RAISE EXCEPTION
            '% Services require NodePorts in this model',
            current_type;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_service_type_ports
BEFORE INSERT OR UPDATE ON service_ports
FOR EACH ROW
EXECUTE FUNCTION validate_service_type_ports();


CREATE OR REPLACE FUNCTION validate_endpoint()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    service_namespace BIGINT;
    pod_namespace BIGINT;
    pod_ready BOOLEAN;
    pod_state_value pod_state;
BEGIN
    SELECT namespace_id
    INTO service_namespace
    FROM services
    WHERE service_id = NEW.service_id;

    SELECT namespace_id, ready, state
    INTO pod_namespace, pod_ready, pod_state_value
    FROM pods
    WHERE pod_id = NEW.pod_id;

    IF service_namespace IS NULL OR pod_namespace IS NULL THEN
        RAISE EXCEPTION 'Service or Pod does not exist';
    END IF;

    IF service_namespace <> pod_namespace THEN
        RAISE EXCEPTION
            'Service endpoints must reference Pods in the same namespace';
    END IF;

    IF NEW.condition = 'Ready'
       AND (NOT pod_ready OR pod_state_value <> 'Running') THEN
        RAISE EXCEPTION
            'Unready Pods cannot be registered as Ready endpoints';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_endpoint
BEFORE INSERT OR UPDATE ON service_endpoints
FOR EACH ROW
EXECUTE FUNCTION validate_endpoint();


-- ============================================================
-- 10. SERVICE DNS GENERATION
-- ============================================================

CREATE OR REPLACE FUNCTION register_service_dns()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    namespace_value VARCHAR(63);
    domain_value VARCHAR(253);
    hostname_value VARCHAR(253);
BEGIN
    SELECT n.namespace_name, c.cluster_domain
    INTO namespace_value, domain_value
    FROM namespaces n
    JOIN clusters c ON c.cluster_id = n.cluster_id
    WHERE n.namespace_id = NEW.namespace_id;

    hostname_value :=
        NEW.service_name || '.' ||
        namespace_value || '.svc.' ||
        domain_value;

    INSERT INTO dns_records (
        service_id,
        hostname,
        record_type,
        record_value,
        ttl_seconds
    )
    VALUES (
        NEW.service_id,
        hostname_value,
        'A',
        NEW.cluster_ip,
        30
    )
    ON CONFLICT (hostname, record_type)
    DO UPDATE SET
        service_id = EXCLUDED.service_id,
        record_value = EXCLUDED.record_value;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_register_service_dns
AFTER INSERT OR UPDATE OF cluster_ip ON services
FOR EACH ROW
EXECUTE FUNCTION register_service_dns();


-- ============================================================
-- 11. ENDPOINT RECONCILIATION FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION reconcile_service(
    p_service_id BIGINT
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    current_service services%ROWTYPE;
    matched_count INTEGER;
BEGIN
    SELECT *
    INTO current_service
    FROM services
    WHERE service_id = p_service_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Service % not found', p_service_id;
    END IF;

    -- Remove stale endpoint registrations.
    DELETE FROM service_endpoints se
    WHERE se.service_id = p_service_id
      AND NOT EXISTS (
          SELECT 1
          FROM pods p
          WHERE p.pod_id = se.pod_id
            AND p.namespace_id = current_service.namespace_id
            AND p.ready = TRUE
            AND p.state = 'Running'
            AND NOT EXISTS (
                SELECT 1
                FROM service_selectors ss
                WHERE ss.service_id = p_service_id
                  AND NOT EXISTS (
                      SELECT 1
                      FROM pod_labels pl
                      WHERE pl.pod_id = p.pod_id
                        AND pl.label_key = ss.label_key
                        AND pl.label_value = ss.label_value
                  )
            )
      );

    -- Insert eligible Pods matching all Service selector labels.
    INSERT INTO service_endpoints (
        service_id,
        pod_id,
        condition
    )
    SELECT
        current_service.service_id,
        p.pod_id,
        'Ready'
    FROM pods p
    WHERE p.namespace_id = current_service.namespace_id
      AND p.ready = TRUE
      AND p.state = 'Running'
      AND EXISTS (
          SELECT 1
          FROM service_selectors ss
          WHERE ss.service_id = p_service_id
      )
      AND NOT EXISTS (
          SELECT 1
          FROM service_selectors ss
          WHERE ss.service_id = p_service_id
            AND NOT EXISTS (
                SELECT 1
                FROM pod_labels pl
                WHERE pl.pod_id = p.pod_id
                  AND pl.label_key = ss.label_key
                  AND pl.label_value = ss.label_value
            )
      )
    ON CONFLICT (service_id, pod_id)
    DO UPDATE SET
        condition = 'Ready',
        last_updated = CURRENT_TIMESTAMP;

    SELECT COUNT(*)
    INTO matched_count
    FROM service_endpoints
    WHERE service_id = p_service_id
      AND condition = 'Ready';

    UPDATE services
    SET state = CASE
        WHEN matched_count > 0 THEN 'Active'::service_state
        ELSE 'Pending'::service_state
    END
    WHERE service_id = p_service_id;

    RETURN matched_count;
END;
$$;


-- ============================================================
-- 12. SERVICE ELIGIBILITY VIEW
-- ============================================================

CREATE OR REPLACE VIEW service_eligibility AS
SELECT
    s.service_id,
    s.service_name,
    n.namespace_name,
    s.service_type,
    s.cluster_ip,
    s.external_ip,
    s.state,
    COUNT(se.endpoint_id) FILTER (
        WHERE se.condition = 'Ready'
    ) AS ready_endpoints,
    CASE
        WHEN COUNT(se.endpoint_id) FILTER (
            WHERE se.condition = 'Ready'
        ) > 0 THEN TRUE
        ELSE FALSE
    END AS has_healthy_backend
FROM services s
JOIN namespaces n
    ON n.namespace_id = s.namespace_id
LEFT JOIN service_endpoints se
    ON se.service_id = s.service_id
GROUP BY
    s.service_id,
    s.service_name,
    n.namespace_name,
    s.service_type,
    s.cluster_ip,
    s.external_ip,
    s.state;


-- ============================================================
-- 13. DNS RESOLUTION FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION resolve_service_dns(
    p_hostname VARCHAR
)
RETURNS INET
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    resolved_ip INET;
BEGIN
    SELECT record_value
    INTO resolved_ip
    FROM dns_records
    WHERE hostname = p_hostname
      AND record_type = 'A';

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'DNS record not found: %',
            p_hostname;
    END IF;

    RETURN resolved_ip;
END;
$$;


-- ============================================================
-- 14. CONNECTION ELIGIBILITY FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION check_service_connectivity(
    p_service_id BIGINT,
    p_port INTEGER
)
RETURNS TABLE (
    eligible BOOLEAN,
    reason TEXT,
    endpoint_count BIGINT
)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    current_service services%ROWTYPE;
    ready_count BIGINT;
    port_exists BOOLEAN;
BEGIN
    SELECT *
    INTO current_service
    FROM services
    WHERE service_id = p_service_id;

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT FALSE, 'Service not found'::TEXT, 0::BIGINT;
        RETURN;
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM service_ports sp
        WHERE sp.service_id = p_service_id
          AND sp.service_port = p_port
    )
    INTO port_exists;

    SELECT COUNT(*)
    INTO ready_count
    FROM service_endpoints se
    WHERE se.service_id = p_service_id
      AND se.condition = 'Ready';

    IF NOT port_exists THEN
        RETURN QUERY
        SELECT FALSE, 'Service port not exposed'::TEXT, ready_count;
        RETURN;
    END IF;

    IF ready_count = 0 THEN
        RETURN QUERY
        SELECT FALSE, 'No healthy endpoints'::TEXT, ready_count;
        RETURN;
    END IF;

    RETURN QUERY
    SELECT TRUE, 'Service connection eligible'::TEXT, ready_count;
END;
$$;


-- ============================================================
-- 15. SAMPLE CLUSTER DATA
-- ============================================================

INSERT INTO clusters (
    cluster_name,
    cluster_domain,
    service_cidr,
    pod_cidr
)
VALUES (
    'production-cluster',
    'cluster.local',
    '10.96.0.0/24',
    '10.244.0.0/16'
);

INSERT INTO namespaces (
    cluster_id,
    namespace_name
)
SELECT cluster_id, namespace_name
FROM clusters
CROSS JOIN (
    VALUES
        ('production'),
        ('monitoring'),
        ('development')
) AS n(namespace_name)
WHERE cluster_name = 'production-cluster';

INSERT INTO nodes (
    cluster_id,
    node_name,
    node_ip
)
SELECT
    cluster_id,
    node_name,
    node_ip::inet
FROM clusters
CROSS JOIN (
    VALUES
        ('worker-1', '192.168.1.10'),
        ('worker-2', '192.168.1.11')
) AS n(node_name, node_ip)
WHERE cluster_name = 'production-cluster';

INSERT INTO pods (
    namespace_id,
    node_id,
    pod_name,
    pod_ip,
    state,
    ready
)
SELECT
    ns.namespace_id,
    nd.node_id,
    sample.pod_name,
    sample.pod_ip::inet,
    sample.state::pod_state,
    sample.ready
FROM (
    VALUES
        ('production', 'api-1', 'worker-1',
         '10.244.1.10', 'Running', TRUE),
        ('production', 'api-2', 'worker-2',
         '10.244.2.10', 'Running', TRUE),
        ('production', 'frontend-1', 'worker-1',
         '10.244.1.20', 'Running', TRUE),
        ('monitoring', 'metrics-1', 'worker-2',
         '10.244.3.10', 'Running', TRUE),
        ('production', 'api-failed', 'worker-1',
         '10.244.1.30', 'Failed', FALSE)
) AS sample(
    namespace_name,
    pod_name,
    node_name,
    pod_ip,
    state,
    ready
)
JOIN namespaces ns
    ON ns.namespace_name = sample.namespace_name
JOIN nodes nd
    ON nd.node_name = sample.node_name;


-- ============================================================
-- 16. POD LABEL DATA
-- ============================================================

INSERT INTO pod_labels (
    pod_id,
    label_key,
    label_value
)
SELECT
    p.pod_id,
    labels.label_key,
    labels.label_value
FROM (
    VALUES
        ('production', 'api-1', 'app', 'api'),
        ('production', 'api-1', 'tier', 'backend'),
        ('production', 'api-2', 'app', 'api'),
        ('production', 'api-2', 'tier', 'backend'),
        ('production', 'frontend-1', 'app', 'frontend'),
        ('monitoring', 'metrics-1', 'app', 'metrics'),
        ('production', 'api-failed', 'app', 'api')
) AS labels(
    namespace_name,
    pod_name,
    label_key,
    label_value
)
JOIN pods p
    ON p.pod_name = labels.pod_name
JOIN namespaces ns
    ON ns.namespace_id = p.namespace_id
   AND ns.namespace_name = labels.namespace_name;


-- ============================================================
-- 17. CREATE SERVICE RESOURCES
-- ============================================================

INSERT INTO services (
    namespace_id,
    service_name,
    service_type,
    cluster_ip,
    selector
)
SELECT
    ns.namespace_id,
    sample.service_name,
    sample.service_type::service_type,
    sample.cluster_ip::inet,
    sample.selector::jsonb
FROM (
    VALUES
        ('production', 'api-internal', 'ClusterIP',
         '10.96.0.10', '{"app":"api"}'),
        ('production', 'frontend-public', 'NodePort',
         '10.96.0.11', '{"app":"frontend"}'),
        ('production', 'api-external', 'LoadBalancer',
         '10.96.0.12', '{"app":"api"}'),
        ('monitoring', 'metrics', 'ClusterIP',
         '10.96.0.13', '{"app":"metrics"}')
) AS sample(
    namespace_name,
    service_name,
    service_type,
    cluster_ip,
    selector
)
JOIN namespaces ns
    ON ns.namespace_name = sample.namespace_name
ON CONFLICT (namespace_id, service_name) DO NOTHING;

UPDATE services
SET external_ip = '203.0.113.10'::inet
WHERE service_name = 'api-external';

-- ============================================================
-- 18. SERVICE PORT DATA
-- ============================================================

INSERT INTO service_ports (
    service_id,
    port_name,
    protocol,
    service_port,
    target_port,
    node_port
)
SELECT
    s.service_id,
    sample.port_name,
    sample.protocol::network_protocol,
    sample.service_port,
    sample.target_port,
    sample.node_port
FROM (
    VALUES
        ('production', 'api-internal', 'http',
         'TCP', 80, 8080, NULL::INTEGER),
        ('production', 'frontend-public', 'http',
         'TCP', 80, 3000, 30080),
        ('production', 'api-external', 'https',
         'TCP', 443, 8080, 30443),
        ('monitoring', 'metrics', 'metrics',
         'TCP', 9090, 9090, NULL::INTEGER)
) AS sample(
    namespace_name,
    service_name,
    port_name,
    protocol,
    service_port,
    target_port,
    node_port
)
JOIN services s
    ON s.service_name = sample.service_name
JOIN namespaces ns
    ON ns.namespace_id = s.namespace_id
   AND ns.namespace_name = sample.namespace_name
ON CONFLICT DO NOTHING;

-- ============================================================
-- 19. SELECTOR CONFIGURATION
-- ============================================================

INSERT INTO service_selectors (
    service_id,
    label_key,
    label_value
)
SELECT
    s.service_id,
    selector.label_key,
    selector.label_value
FROM (
    VALUES
        ('production', 'api-internal', 'app', 'api'),
        ('production', 'frontend-public', 'app', 'frontend'),
        ('production', 'api-external', 'app', 'api'),
        ('monitoring', 'metrics', 'app', 'metrics')
) AS selector(
    namespace_name,
    service_name,
    label_key,
    label_value
)
JOIN services s
    ON s.service_name = selector.service_name
JOIN namespaces ns
    ON ns.namespace_id = s.namespace_id
   AND ns.namespace_name = selector.namespace_name
ON CONFLICT DO NOTHING;

-- ============================================================
-- 20. INITIAL ENDPOINT RECONCILIATION
-- ============================================================

DO $$
DECLARE
    current_id BIGINT;
BEGIN
    FOR current_id IN
        SELECT service_id FROM services
    LOOP
        PERFORM reconcile_service(current_id);
    END LOOP;
END;
$$;

-- ============================================================
-- 21. DNS QUERIES
-- ============================================================

-- Full Service DNS name.
SELECT
    hostname,
    record_type,
    record_value,
    ttl_seconds
FROM dns_records
ORDER BY hostname;

-- Resolve the API Service.
SELECT resolve_service_dns(
    'api-internal.production.svc.cluster.local'
) AS resolved_ip;

-- ============================================================
-- 22. SERVICE DISCOVERY
-- ============================================================

-- Discover Services by namespace and type.
SELECT
    s.service_name,
    s.service_type,
    s.cluster_ip,
    s.external_ip,
    s.state
FROM services s
JOIN namespaces n
    ON n.namespace_id = s.namespace_id
WHERE n.namespace_name = 'production'
ORDER BY s.service_name;

-- ============================================================
-- 23. ENDPOINT RETRIEVAL
-- ============================================================

SELECT
    s.service_name,
    p.pod_name,
    p.pod_ip,
    se.condition
FROM service_endpoints se
JOIN services s
    ON s.service_id = se.service_id
JOIN pods p
    ON p.pod_id = se.pod_id
WHERE se.condition = 'Ready'
ORDER BY s.service_name, p.pod_name;

-- ============================================================
-- 24. ELIGIBILITY AND CONNECTIVITY REPORT
-- ============================================================

SELECT *
FROM service_eligibility
ORDER BY namespace_name, service_name;

SELECT
    s.service_name,
    sp.service_port,
    sp.target_port,
    sp.node_port,
    result.eligible,
    result.reason,
    result.endpoint_count
FROM services s
JOIN service_ports sp
    ON sp.service_id = s.service_id
CROSS JOIN LATERAL check_service_connectivity(
    s.service_id,
    sp.service_port
) AS result
ORDER BY s.service_name;

-- ============================================================
-- 25. AGGREGATION
-- ============================================================

SELECT
    n.namespace_name,
    s.service_type,
    COUNT(DISTINCT s.service_id) AS service_count,
    COUNT(se.endpoint_id) FILTER (
        WHERE se.condition = 'Ready'
    ) AS healthy_endpoint_count
FROM services s
JOIN namespaces n
    ON n.namespace_id = s.namespace_id
LEFT JOIN service_endpoints se
    ON se.service_id = s.service_id
GROUP BY n.namespace_name, s.service_type
ORDER BY n.namespace_name, s.service_type;

-- ============================================================
-- 26. FAILURE SCENARIO
-- ============================================================

-- Temporarily mark one API Pod as unavailable.
UPDATE pods
SET ready = FALSE
WHERE pod_name = 'api-1';

-- Reconcile affected Services.
DO $$
DECLARE
    current_id BIGINT;
BEGIN
    FOR current_id IN
        SELECT service_id
        FROM services s
        JOIN namespaces n USING (namespace_id)
        WHERE n.namespace_name = 'production'
          AND s.service_name IN (
              'api-internal',
              'api-external'
          )
    LOOP
        PERFORM reconcile_service(current_id);
    END LOOP;
END;
$$;

-- Verify remaining healthy API endpoints.
SELECT
    s.service_name,
    s.state,
    COUNT(se.endpoint_id) FILTER (
        WHERE se.condition = 'Ready'
    ) AS healthy_endpoints
FROM services s
LEFT JOIN service_endpoints se
    ON se.service_id = s.service_id
WHERE s.service_name IN ('api-internal', 'api-external')
GROUP BY s.service_id, s.service_name, s.state;

-- Restore readiness.
UPDATE pods
SET ready = TRUE
WHERE pod_name = 'api-1';

DO $$
DECLARE
    current_id BIGINT;
BEGIN
    FOR current_id IN
        SELECT service_id
        FROM services s
        JOIN namespaces n USING (namespace_id)
        WHERE n.namespace_name = 'production'
          AND s.service_name IN (
              'api-internal',
              'api-external'
          )
    LOOP
        PERFORM reconcile_service(current_id);
    END LOOP;
END;
$$;

-- ============================================================
-- 27. INVALID CONFIGURATION EXAMPLE
-- ============================================================

-- The following statement is intentionally excluded from
-- execution because it violates the NodePort range constraint.
--
-- INSERT INTO service_ports (
--     service_id, port_name, protocol,
--     service_port, target_port, node_port
-- )
-- VALUES (1, 'invalid', 'TCP', 80, 8080, 40000);

-- ============================================================
-- 28. TRANSACTIONAL SERVICE REMOVAL EXAMPLE
-- ============================================================

-- Execute as a transaction to preserve referential integrity.
-- The sample Service is restored by rolling back.

SAVEPOINT before_service_removal;

DELETE FROM services
WHERE service_name = 'metrics';

ROLLBACK TO SAVEPOINT before_service_removal;

RELEASE SAVEPOINT before_service_removal;

-- ============================================================
-- 29. FINAL DATABASE REPORT
-- ============================================================

SELECT
    c.cluster_name,
    n.namespace_name,
    s.service_name,
    s.service_type,
    s.cluster_ip,
    s.external_ip,
    s.state,
    COUNT(se.endpoint_id) FILTER (
        WHERE se.condition = 'Ready'
    ) AS ready_endpoints
FROM services s
JOIN namespaces n
    ON n.namespace_id = s.namespace_id
JOIN clusters c
    ON c.cluster_id = n.cluster_id
LEFT JOIN service_endpoints se
    ON se.service_id = s.service_id
GROUP BY
    c.cluster_name,
    n.namespace_name,
    s.service_id,
    s.service_name,
    s.service_type,
    s.cluster_ip,
    s.external_ip,
    s.state
ORDER BY
    n.namespace_name,
    s.service_name;

COMMIT;
