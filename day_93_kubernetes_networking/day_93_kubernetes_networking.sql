-- ============================================================
-- KUBERNETES NETWORKING MANAGEMENT DATABASE
-- PostgreSQL 15+
--
-- Models:
--   1. Clusters and namespaces
--   2. Nodes and CNI configuration
--   3. Pod IP allocation
--   4. Pods and container ports
--   5. Kubernetes Services and endpoints
--   6. NetworkPolicies and policy rules
--   7. Ingress resources and routing rules
--   8. Network connection events
--   9. Connectivity evaluation
--  10. Network diagnostics and reporting
--
-- The database models the control-plane and audit metadata.
-- Actual packet forwarding and CNI plugin execution remain
-- responsibilities of the Kubernetes networking components.
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS k8s_network;

SET search_path TO k8s_network, public;

-- ============================================================
-- ENUM TYPES
-- ============================================================

CREATE TYPE pod_status AS ENUM (
    'Pending',
    'Running',
    'Failed',
    'Terminating'
);

CREATE TYPE network_protocol AS ENUM (
    'TCP',
    'UDP'
);

CREATE TYPE policy_direction AS ENUM (
    'Ingress',
    'Egress'
);

CREATE TYPE connection_status AS ENUM (
    'Allowed',
    'Denied',
    'Pending'
);

CREATE TYPE service_type AS ENUM (
    'ClusterIP',
    'NodePort',
    'LoadBalancer'
);

CREATE TYPE ingress_path_type AS ENUM (
    'Exact',
    'Prefix',
    'ImplementationSpecific'
);

-- ============================================================
-- CLUSTERS
-- ============================================================

CREATE TABLE clusters (
    cluster_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_name VARCHAR(100) NOT NULL UNIQUE,

    kubernetes_version VARCHAR(30) NOT NULL,

    pod_cidr CIDR NOT NULL,

    service_cidr CIDR NOT NULL,

    cni_plugin VARCHAR(100) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (pod_cidr <> service_cidr)
);

-- ============================================================
-- NAMESPACES
-- ============================================================

CREATE TABLE namespaces (
    namespace_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id),

    namespace_name VARCHAR(63) NOT NULL,

    labels JSONB NOT NULL DEFAULT '{}'::jsonb,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (cluster_id, namespace_name),

    CHECK (jsonb_typeof(labels) = 'object')
);

CREATE INDEX idx_namespaces_cluster
ON namespaces(cluster_id);

-- ============================================================
-- NODES
-- ============================================================

CREATE TABLE nodes (
    node_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id),

    node_name VARCHAR(253) NOT NULL,

    node_ip INET NOT NULL,

    pod_cidr CIDR,

    ready BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (cluster_id, node_name),

    UNIQUE (cluster_id, node_ip)
);

CREATE INDEX idx_nodes_ready
ON nodes(cluster_id, ready);

-- ============================================================
-- PODS
-- ============================================================

CREATE TABLE pods (
    pod_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id),

    node_id BIGINT
        REFERENCES nodes(node_id),

    pod_name VARCHAR(253) NOT NULL,

    pod_ip INET,

    labels JSONB NOT NULL DEFAULT '{}'::jsonb,

    status pod_status NOT NULL DEFAULT 'Pending',

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (namespace_id, pod_name),

    CHECK (jsonb_typeof(labels) = 'object')
);

CREATE UNIQUE INDEX idx_pods_unique_ip
ON pods(pod_ip)
WHERE pod_ip IS NOT NULL;

CREATE INDEX idx_pods_namespace_status
ON pods(namespace_id, status);

CREATE INDEX idx_pods_labels
ON pods USING GIN(labels);

CREATE INDEX idx_pods_node
ON pods(node_id);

-- ============================================================
-- POD CONTAINER PORTS
-- ============================================================

CREATE TABLE pod_ports (
    pod_port_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    pod_id BIGINT NOT NULL
        REFERENCES pods(pod_id)
        ON DELETE CASCADE,

    container_port INTEGER NOT NULL,

    protocol network_protocol NOT NULL DEFAULT 'TCP',

    UNIQUE (pod_id, container_port, protocol),

    CHECK (container_port BETWEEN 1 AND 65535)
);

CREATE INDEX idx_pod_ports_lookup
ON pod_ports(pod_id, container_port, protocol);

-- ============================================================
-- CNI IP ALLOCATION RECORDS
-- ============================================================

CREATE TABLE ip_allocations (
    allocation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id),

    pod_id BIGINT NOT NULL
        REFERENCES pods(pod_id)
        ON DELETE CASCADE,

    allocated_ip INET NOT NULL,

    allocated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    released_at TIMESTAMPTZ,

    UNIQUE (cluster_id, allocated_ip),

    CHECK (
        released_at IS NULL OR released_at >= allocated_at
    )
);

CREATE UNIQUE INDEX idx_active_ip_allocations
ON ip_allocations(cluster_id, allocated_ip)
WHERE released_at IS NULL;

CREATE INDEX idx_ip_allocations_pod
ON ip_allocations(pod_id, allocated_at DESC);

-- ============================================================
-- SERVICE RESOURCES
-- ============================================================

CREATE TABLE services (
    service_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id),

    service_name VARCHAR(253) NOT NULL,

    service_type service_type NOT NULL DEFAULT 'ClusterIP',

    cluster_ip INET,

    selector JSONB NOT NULL DEFAULT '{}'::jsonb,

    service_port INTEGER NOT NULL,

    target_port INTEGER NOT NULL,

    protocol network_protocol NOT NULL DEFAULT 'TCP',

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (namespace_id, service_name),

    CHECK (service_port BETWEEN 1 AND 65535),

    CHECK (target_port BETWEEN 1 AND 65535),

    CHECK (jsonb_typeof(selector) = 'object')
);

CREATE UNIQUE INDEX idx_services_cluster_ip
ON services(cluster_ip)
WHERE cluster_ip IS NOT NULL;

CREATE INDEX idx_services_namespace
ON services(namespace_id);

CREATE INDEX idx_services_selector
ON services USING GIN(selector);

-- ============================================================
-- SERVICE ENDPOINTS
-- ============================================================

CREATE TABLE service_endpoints (
    endpoint_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    service_id BIGINT NOT NULL
        REFERENCES services(service_id)
        ON DELETE CASCADE,

    pod_id BIGINT NOT NULL
        REFERENCES pods(pod_id)
        ON DELETE CASCADE,

    ready BOOLEAN NOT NULL DEFAULT TRUE,

    endpoint_port INTEGER NOT NULL,

    protocol network_protocol NOT NULL DEFAULT 'TCP',

    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (service_id, pod_id, endpoint_port, protocol),

    CHECK (endpoint_port BETWEEN 1 AND 65535)
);

CREATE INDEX idx_service_endpoints_ready
ON service_endpoints(service_id, ready);

CREATE INDEX idx_service_endpoints_pod
ON service_endpoints(pod_id);

-- ============================================================
-- NETWORK POLICIES
-- ============================================================

CREATE TABLE network_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id),

    policy_name VARCHAR(253) NOT NULL,

    pod_selector JSONB NOT NULL DEFAULT '{}'::jsonb,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (namespace_id, policy_name),

    CHECK (jsonb_typeof(pod_selector) = 'object')
);

CREATE INDEX idx_network_policies_namespace
ON network_policies(namespace_id);

CREATE INDEX idx_network_policies_selector
ON network_policies USING GIN(pod_selector);

-- ============================================================
-- NETWORK POLICY DIRECTIONS
-- ============================================================

CREATE TABLE network_policy_directions (
    policy_id BIGINT NOT NULL
        REFERENCES network_policies(policy_id)
        ON DELETE CASCADE,

    direction policy_direction NOT NULL,

    PRIMARY KEY (policy_id, direction)
);

-- ============================================================
-- NETWORK POLICY RULES
-- ============================================================

CREATE TABLE network_policy_rules (
    rule_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    policy_id BIGINT NOT NULL
        REFERENCES network_policies(policy_id)
        ON DELETE CASCADE,

    direction policy_direction NOT NULL,

    rule_order INTEGER NOT NULL DEFAULT 0,

    peer_namespace_id BIGINT
        REFERENCES namespaces(namespace_id),

    peer_pod_selector JSONB NOT NULL DEFAULT '{}'::jsonb,

    port_number INTEGER,

    protocol network_protocol NOT NULL DEFAULT 'TCP',

    UNIQUE (policy_id, direction, rule_order),

    CHECK (port_number IS NULL OR port_number BETWEEN 1 AND 65535),

    CHECK (jsonb_typeof(peer_pod_selector) = 'object')
);

CREATE INDEX idx_network_policy_rules_policy
ON network_policy_rules(policy_id, direction);

CREATE INDEX idx_network_policy_rules_peer
ON network_policy_rules USING GIN(peer_pod_selector);

-- ============================================================
-- INGRESS RESOURCES
-- ============================================================

CREATE TABLE ingress_resources (
    ingress_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id),

    ingress_name VARCHAR(253) NOT NULL,

    ingress_class VARCHAR(100),

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (namespace_id, ingress_name)
);

CREATE TABLE ingress_rules (
    ingress_rule_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    ingress_id BIGINT NOT NULL
        REFERENCES ingress_resources(ingress_id)
        ON DELETE CASCADE,

    host VARCHAR(253) NOT NULL,

    path VARCHAR(2048) NOT NULL,

    path_type ingress_path_type NOT NULL DEFAULT 'Prefix',

    service_id BIGINT NOT NULL
        REFERENCES services(service_id),

    service_port INTEGER NOT NULL,

    CHECK (path LIKE '/%'),

    CHECK (service_port BETWEEN 1 AND 65535)
);

CREATE INDEX idx_ingress_host_path
ON ingress_rules(host, path);

CREATE INDEX idx_ingress_service
ON ingress_rules(service_id);

-- ============================================================
-- NETWORK CONNECTION AUDIT
-- ============================================================

CREATE TABLE network_connections (
    connection_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    source_pod_id BIGINT
        REFERENCES pods(pod_id)
        ON DELETE SET NULL,

    destination_pod_id BIGINT
        REFERENCES pods(pod_id)
        ON DELETE SET NULL,

    destination_port INTEGER NOT NULL,

    protocol network_protocol NOT NULL DEFAULT 'TCP',

    status connection_status NOT NULL DEFAULT 'Pending',

    denial_reason TEXT,

    evaluated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (destination_port BETWEEN 1 AND 65535),

    CHECK (
        status <> 'Denied' OR denial_reason IS NOT NULL
    )
);

CREATE INDEX idx_network_connections_status
ON network_connections(status, evaluated_at DESC);

CREATE INDEX idx_network_connections_source
ON network_connections(source_pod_id, evaluated_at DESC);

CREATE INDEX idx_network_connections_destination
ON network_connections(destination_pod_id);

-- ============================================================
-- FUNCTION: UPDATE POD TIMESTAMP
-- ============================================================

CREATE OR REPLACE FUNCTION update_pod_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_pod_updated_at
BEFORE UPDATE ON pods
FOR EACH ROW
EXECUTE FUNCTION update_pod_timestamp();

-- ============================================================
-- FUNCTION: VALIDATE POD IP AGAINST CLUSTER CIDR
-- ============================================================

CREATE OR REPLACE FUNCTION validate_pod_ip()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    expected_cidr CIDR;
BEGIN
    IF NEW.pod_ip IS NULL THEN
        RETURN NEW;
    END IF;

    SELECT c.pod_cidr
    INTO expected_cidr
    FROM namespaces n
    JOIN clusters c ON c.cluster_id = n.cluster_id
    WHERE n.namespace_id = NEW.namespace_id;

    IF expected_cidr IS NULL THEN
        RAISE EXCEPTION 'Namespace cluster CIDR not found';
    END IF;

    IF NOT (NEW.pod_ip <<= expected_cidr) THEN
        RAISE EXCEPTION
            'Pod IP % is outside Pod CIDR %',
            NEW.pod_ip,
            expected_cidr;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_pod_ip
BEFORE INSERT OR UPDATE OF pod_ip ON pods
FOR EACH ROW
EXECUTE FUNCTION validate_pod_ip();

-- ============================================================
-- FUNCTION: SERVICE ENDPOINT RECONCILIATION
-- ============================================================

CREATE OR REPLACE FUNCTION reconcile_service(
    requested_service_id BIGINT
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    service_record RECORD;
    endpoint_count INTEGER;
BEGIN
    SELECT
        s.service_id,
        s.namespace_id,
        s.selector,
        s.target_port,
        s.protocol
    INTO service_record
    FROM services s
    WHERE s.service_id = requested_service_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Service % not found',
            requested_service_id;
    END IF;

    DELETE FROM service_endpoints
    WHERE service_id = requested_service_id;

    INSERT INTO service_endpoints (
        service_id,
        pod_id,
        ready,
        endpoint_port,
        protocol
    )
    SELECT
        service_record.service_id,
        p.pod_id,
        TRUE,
        service_record.target_port,
        service_record.protocol
    FROM pods p
    JOIN pod_ports pp
        ON pp.pod_id = p.pod_id
    WHERE p.namespace_id = service_record.namespace_id
      AND p.status = 'Running'
      AND pp.container_port = service_record.target_port
      AND pp.protocol = service_record.protocol
      AND p.labels @> service_record.selector;

    GET DIAGNOSTICS endpoint_count = ROW_COUNT;

    RETURN endpoint_count;
END;
$$;

-- ============================================================
-- FUNCTION: DETERMINE NETWORK POLICY ELIGIBILITY
-- ============================================================

CREATE OR REPLACE FUNCTION evaluate_network_connection(
    requested_source BIGINT,
    requested_destination BIGINT,
    requested_port INTEGER,
    requested_protocol network_protocol
)
RETURNS connection_status
LANGUAGE plpgsql
AS $$
DECLARE
    source_record RECORD;
    destination_record RECORD;

    direction_record RECORD;
    rule_record RECORD;

    direction_isolated BOOLEAN;
    direction_allowed BOOLEAN;

    peer_matches BOOLEAN;
    current_direction policy_direction;
BEGIN
    IF requested_port NOT BETWEEN 1 AND 65535 THEN
        RAISE EXCEPTION 'Invalid destination port';
    END IF;

    SELECT *
    INTO source_record
    FROM pods
    WHERE pod_id = requested_source
      AND status = 'Running';

    IF NOT FOUND THEN
        RETURN 'Denied';
    END IF;

    SELECT *
    INTO destination_record
    FROM pods
    WHERE pod_id = requested_destination
      AND status = 'Running';

    IF NOT FOUND THEN
        RETURN 'Denied';
    END IF;

    -- Same Pod communication is treated as locally allowed
    -- in this simplified connection model.
    IF requested_source = requested_destination THEN
        RETURN 'Allowed';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pod_ports
        WHERE pod_id = requested_destination
          AND container_port = requested_port
          AND protocol = requested_protocol
    ) THEN
        RETURN 'Denied';
    END IF;

    -- Ingress and egress isolation are independent.
    FOREACH current_direction IN ARRAY
        ARRAY['Egress'::policy_direction, 'Ingress'::policy_direction]
    LOOP
        direction_isolated := FALSE;
        direction_allowed := FALSE;

        FOR direction_record IN
            SELECT
                np.policy_id,
                np.pod_selector,
                np.namespace_id
            FROM network_policies np
            JOIN network_policy_directions npd
                ON npd.policy_id = np.policy_id
            WHERE npd.direction = current_direction
              AND np.namespace_id = CASE
                    WHEN current_direction = 'Ingress'
                    THEN destination_record.namespace_id
                    ELSE source_record.namespace_id
                  END
        LOOP
            IF current_direction = 'Ingress' THEN
                IF NOT (
                    destination_record.labels @>
                    direction_record.pod_selector
                ) THEN
                    CONTINUE;
                END IF;
            ELSE
                IF NOT (
                    source_record.labels @>
                    direction_record.pod_selector
                ) THEN
                    CONTINUE;
                END IF;
            END IF;

            direction_isolated := TRUE;

            FOR rule_record IN
                SELECT *
                FROM network_policy_rules
                WHERE policy_id = direction_record.policy_id
                  AND direction = current_direction
            LOOP
                IF rule_record.port_number IS NOT NULL
                   AND rule_record.port_number <> requested_port THEN
                    CONTINUE;
                END IF;

                IF rule_record.protocol <> requested_protocol THEN
                    CONTINUE;
                END IF;

                IF current_direction = 'Ingress' THEN
                    peer_matches :=
                        (
                            rule_record.peer_namespace_id IS NULL
                            OR rule_record.peer_namespace_id =
                                source_record.namespace_id
                        )
                        AND
                        (
                            source_record.labels @>
                            rule_record.peer_pod_selector
                        );
                ELSE
                    peer_matches :=
                        (
                            rule_record.peer_namespace_id IS NULL
                            OR rule_record.peer_namespace_id =
                                destination_record.namespace_id
                        )
                        AND
                        (
                            destination_record.labels @>
                            rule_record.peer_pod_selector
                        );
                END IF;

                IF peer_matches THEN
                    direction_allowed := TRUE;
                    EXIT;
                END IF;
            END LOOP;
        END LOOP;

        IF direction_isolated AND NOT direction_allowed THEN
            RETURN 'Denied';
        END IF;
    END LOOP;

    RETURN 'Allowed';
END;
$$;

-- ============================================================
-- FUNCTION: RECORD NETWORK DECISION
-- ============================================================

CREATE OR REPLACE FUNCTION record_network_connection(
    requested_source BIGINT,
    requested_destination BIGINT,
    requested_port INTEGER,
    requested_protocol network_protocol
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    result connection_status;
    generated_id BIGINT;
BEGIN
    result := evaluate_network_connection(
        requested_source,
        requested_destination,
        requested_port,
        requested_protocol
    );

    INSERT INTO network_connections (
        source_pod_id,
        destination_pod_id,
        destination_port,
        protocol,
        status,
        denial_reason
    )
    VALUES (
        requested_source,
        requested_destination,
        requested_port,
        requested_protocol,
        result,
        CASE
            WHEN result = 'Denied'
            THEN 'Network policy or endpoint validation denied traffic'
            ELSE NULL
        END
    )
    RETURNING connection_id INTO generated_id;

    RETURN generated_id;
END;
$$;

-- ============================================================
-- VIEW: POD NETWORK INVENTORY
-- ============================================================

CREATE OR REPLACE VIEW v_pod_network_inventory AS
SELECT
    p.pod_id,
    p.pod_name,
    n.namespace_name,
    nd.node_name,
    p.pod_ip,
    p.status,
    p.labels,
    COUNT(DISTINCT pp.pod_port_id) AS exposed_ports,
    p.created_at
FROM pods p
JOIN namespaces n
    ON n.namespace_id = p.namespace_id
LEFT JOIN nodes nd
    ON nd.node_id = p.node_id
LEFT JOIN pod_ports pp
    ON pp.pod_id = p.pod_id
GROUP BY
    p.pod_id,
    p.pod_name,
    n.namespace_name,
    nd.node_name,
    p.pod_ip,
    p.status,
    p.labels,
    p.created_at;

-- ============================================================
-- VIEW: SERVICE ENDPOINT REPORT
-- ============================================================

CREATE OR REPLACE VIEW v_service_endpoint_report AS
SELECT
    s.service_id,
    s.service_name,
    n.namespace_name,
    s.cluster_ip,
    s.service_port,
    s.target_port,
    s.protocol,
    COUNT(se.endpoint_id) FILTER (
        WHERE se.ready = TRUE
    ) AS ready_endpoints
FROM services s
JOIN namespaces n
    ON n.namespace_id = s.namespace_id
LEFT JOIN service_endpoints se
    ON se.service_id = s.service_id
GROUP BY
    s.service_id,
    s.service_name,
    n.namespace_name,
    s.cluster_ip,
    s.service_port,
    s.target_port,
    s.protocol;

-- ============================================================
-- VIEW: NETWORK SECURITY REPORT
-- ============================================================

CREATE OR REPLACE VIEW v_network_security_report AS
SELECT
    n.namespace_name,
    np.policy_name,
    np.pod_selector,
    array_agg(
        DISTINCT npd.direction
    ) AS protected_directions,
    COUNT(DISTINCT nr.rule_id) AS rule_count
FROM network_policies np
JOIN namespaces n
    ON n.namespace_id = np.namespace_id
LEFT JOIN network_policy_directions npd
    ON npd.policy_id = np.policy_id
LEFT JOIN network_policy_rules nr
    ON nr.policy_id = np.policy_id
GROUP BY
    n.namespace_name,
    np.policy_name,
    np.pod_selector;

-- ============================================================
-- SAMPLE INFRASTRUCTURE
-- ============================================================

INSERT INTO clusters (
    cluster_name,
    kubernetes_version,
    pod_cidr,
    service_cidr,
    cni_plugin
)
VALUES (
    'production-cluster',
    '1.32.0',
    '10.244.0.0/16',
    '10.96.0.0/16',
    'Calico'
);

INSERT INTO namespaces (
    cluster_id,
    namespace_name,
    labels
)
VALUES
(
    1,
    'production',
    '{"environment":"production"}'
),
(
    1,
    'monitoring',
    '{"environment":"monitoring"}'
),
(
    1,
    'development',
    '{"environment":"development"}'
);

INSERT INTO nodes (
    cluster_id,
    node_name,
    node_ip,
    pod_cidr,
    ready
)
VALUES
(
    1,
    'worker-01',
    '192.168.1.11',
    '10.244.1.0/24',
    TRUE
),
(
    1,
    'worker-02',
    '192.168.1.12',
    '10.244.2.0/24',
    TRUE
),
(
    1,
    'worker-03',
    '192.168.1.13',
    '10.244.3.0/24',
    TRUE
);

-- ============================================================
-- SAMPLE PODS
-- ============================================================

INSERT INTO pods (
    namespace_id,
    node_id,
    pod_name,
    pod_ip,
    labels,
    status
)
VALUES
(
    1,
    1,
    'frontend-01',
    '10.244.1.10',
    '{"app":"frontend","tier":"web"}',
    'Running'
),
(
    1,
    2,
    'backend-01',
    '10.244.2.10',
    '{"app":"backend","tier":"application"}',
    'Running'
),
(
    1,
    3,
    'database-01',
    '10.244.3.10',
    '{"app":"database","tier":"data"}',
    'Running'
),
(
    2,
    1,
    'monitoring-01',
    '10.244.1.20',
    '{"app":"monitoring"}',
    'Running'
),
(
    3,
    2,
    'frontend-dev-01',
    '10.244.2.20',
    '{"app":"frontend","tier":"web"}',
    'Running'
);

-- ============================================================
-- SAMPLE POD PORTS
-- ============================================================

INSERT INTO pod_ports (
    pod_id,
    container_port,
    protocol
)
VALUES
(1, 3000, 'TCP'),
(2, 8080, 'TCP'),
(3, 5432, 'TCP'),
(4, 9090, 'TCP'),
(5, 3000, 'TCP');

-- ============================================================
-- SAMPLE IP ALLOCATIONS
-- ============================================================

INSERT INTO ip_allocations (
    cluster_id,
    pod_id,
    allocated_ip
)
VALUES
(1, 1, '10.244.1.10'),
(1, 2, '10.244.2.10'),
(1, 3, '10.244.3.10'),
(1, 4, '10.244.1.20'),
(1, 5, '10.244.2.20');

-- ============================================================
-- SAMPLE SERVICES
-- ============================================================

INSERT INTO services (
    namespace_id,
    service_name,
    service_type,
    cluster_ip,
    selector,
    service_port,
    target_port,
    protocol
)
VALUES
(
    1,
    'backend-service',
    'ClusterIP',
    '10.96.0.10',
    '{"app":"backend"}',
    80,
    8080,
    'TCP'
),
(
    1,
    'database-service',
    'ClusterIP',
    '10.96.0.11',
    '{"app":"database"}',
    5432,
    5432,
    'TCP'
),
(
    2,
    'monitoring-service',
    'ClusterIP',
    '10.96.0.12',
    '{"app":"monitoring"}',
    9090,
    9090,
    'TCP'
);

-- ============================================================
-- RECONCILE SERVICE ENDPOINTS
-- ============================================================

SELECT reconcile_service(1);
SELECT reconcile_service(2);
SELECT reconcile_service(3);

-- ============================================================
-- NETWORK POLICY CONFIGURATION
-- ============================================================

INSERT INTO network_policies (
    namespace_id,
    policy_name,
    pod_selector
)
VALUES
(
    1,
    'backend-ingress-policy',
    '{"app":"backend"}'
),
(
    1,
    'database-ingress-policy',
    '{"app":"database"}'
);

-- Backend policy isolates ingress.
INSERT INTO network_policy_directions (
    policy_id,
    direction
)
VALUES
(1, 'Ingress'),
(2, 'Ingress');

-- Frontend is allowed to access backend on TCP 8080.
INSERT INTO network_policy_rules (
    policy_id,
    direction,
    rule_order,
    peer_namespace_id,
    peer_pod_selector,
    port_number,
    protocol
)
VALUES
(
    1,
    'Ingress',
    1,
    1,
    '{"app":"frontend"}',
    8080,
    'TCP'
);

-- Backend is allowed to access database on TCP 5432.
INSERT INTO network_policy_rules (
    policy_id,
    direction,
    rule_order,
    peer_namespace_id,
    peer_pod_selector,
    port_number,
    protocol
)
VALUES
(
    2,
    'Ingress',
    1,
    1,
    '{"app":"backend"}',
    5432,
    'TCP'
);

-- ============================================================
-- INGRESS CONFIGURATION
-- ============================================================

INSERT INTO ingress_resources (
    namespace_id,
    ingress_name,
    ingress_class
)
VALUES (
    1,
    'application-ingress',
    'nginx'
);

INSERT INTO ingress_rules (
    ingress_id,
    host,
    path,
    path_type,
    service_id,
    service_port
)
VALUES
(
    1,
    'application.example.com',
    '/api',
    'Prefix',
    1,
    80
),
(
    1,
    'application.example.com',
    '/admin',
    'Prefix',
    1,
    80
);

-- ============================================================
-- NETWORK CONNECTION TESTS
-- ============================================================

-- Frontend -> Backend: expected Allowed.
SELECT record_network_connection(
    1,
    2,
    8080,
    'TCP'
);

-- Frontend -> Database: expected Denied.
SELECT record_network_connection(
    1,
    3,
    5432,
    'TCP'
);

-- Backend -> Database: expected Allowed.
SELECT record_network_connection(
    2,
    3,
    5432,
    'TCP'
);

-- Development frontend -> Backend:
-- expected Denied because namespace differs.
SELECT record_network_connection(
    5,
    2,
    8080,
    'TCP'
);

-- Monitoring -> Database:
-- expected Denied because database ingress is isolated.
SELECT record_network_connection(
    4,
    3,
    5432,
    'TCP'
);

-- ============================================================
-- RETRIEVAL QUERIES
-- ============================================================

-- Display all Pod network assignments.
SELECT *
FROM v_pod_network_inventory
ORDER BY namespace_name, pod_name;

-- Display service endpoint status.
SELECT *
FROM v_service_endpoint_report
ORDER BY namespace_name, service_name;

-- Display policy coverage.
SELECT *
FROM v_network_security_report
ORDER BY namespace_name, policy_name;

-- ============================================================
-- NETWORK POLICY EVALUATION
-- ============================================================

SELECT
    source.pod_name AS source_pod,
    destination.pod_name AS destination_pod,
    8080 AS destination_port,
    evaluate_network_connection(
        source.pod_id,
        destination.pod_id,
        8080,
        'TCP'
    ) AS decision
FROM pods source
CROSS JOIN pods destination
WHERE source.pod_name = 'frontend-01'
  AND destination.pod_name = 'backend-01';

-- ============================================================
-- SERVICE ENDPOINT VALIDATION
-- ============================================================

SELECT
    s.service_name,
    COUNT(se.endpoint_id) AS total_endpoints,
    COUNT(se.endpoint_id) FILTER (
        WHERE se.ready = TRUE
    ) AS ready_endpoints
FROM services s
LEFT JOIN service_endpoints se
    ON se.service_id = s.service_id
GROUP BY s.service_id, s.service_name;

-- ============================================================
-- CONNECTION REPORT
-- ============================================================

SELECT
    nc.connection_id,
    source.pod_name AS source_pod,
    destination.pod_name AS destination_pod,
    nc.destination_port,
    nc.protocol,
    nc.status,
    nc.denial_reason,
    nc.evaluated_at
FROM network_connections nc
LEFT JOIN pods source
    ON source.pod_id = nc.source_pod_id
LEFT JOIN pods destination
    ON destination.pod_id = nc.destination_pod_id
ORDER BY nc.evaluated_at DESC;

-- ============================================================
-- AGGREGATION: ALLOWED AND DENIED CONNECTIONS
-- ============================================================

SELECT
    status,
    COUNT(*) AS connection_count
FROM network_connections
GROUP BY status
ORDER BY status;

-- ============================================================
-- SECURITY: IDENTIFY UNPROTECTED DATABASE PODS
-- ============================================================

SELECT
    p.pod_name,
    n.namespace_name
FROM pods p
JOIN namespaces n
    ON n.namespace_id = p.namespace_id
WHERE p.labels @> '{"app":"database"}'
  AND NOT EXISTS (
      SELECT 1
      FROM network_policies np
      JOIN network_policy_directions npd
          ON npd.policy_id = np.policy_id
      WHERE np.namespace_id = p.namespace_id
        AND npd.direction = 'Ingress'
        AND p.labels @> np.pod_selector
  );

-- ============================================================
-- SECURITY: IDENTIFY SERVICES WITHOUT READY ENDPOINTS
-- ============================================================

SELECT
    s.service_name,
    n.namespace_name
FROM services s
JOIN namespaces n
    ON n.namespace_id = s.namespace_id
LEFT JOIN service_endpoints se
    ON se.service_id = s.service_id
   AND se.ready = TRUE
GROUP BY
    s.service_id,
    s.service_name,
    n.namespace_name
HAVING COUNT(se.endpoint_id) = 0;

-- ============================================================
-- INGRESS ROUTE VALIDATION
-- ============================================================

SELECT
    ir.host,
    ir.path,
    ir.path_type,
    s.service_name,
    ir.service_port,
    s.service_port AS configured_service_port,
    ir.service_port = s.service_port AS valid_backend_port
FROM ingress_rules ir
JOIN services s
    ON s.service_id = ir.service_id;

-- ============================================================
-- TRANSACTIONAL WORKFLOW EXAMPLE
-- ============================================================

-- The endpoint reconciliation operation is atomic.
-- If reconciliation fails, the transaction can be rolled back.

BEGIN;

SELECT reconcile_service(1);

UPDATE service_endpoints
SET ready = TRUE,
    updated_at = NOW()
WHERE service_id = 1
  AND pod_id IN (
      SELECT pod_id
      FROM pods
      WHERE status = 'Running'
  );

COMMIT;

-- ============================================================
-- FAILURE SCENARIO: UNAVAILABLE SERVICE
-- ============================================================

-- The following transaction demonstrates endpoint removal.
-- The transaction is rolled back so the sample environment
-- remains intact.

BEGIN;

DELETE FROM service_endpoints
WHERE service_id = 1;

SELECT
    service_name,
    COUNT(endpoint_id) AS remaining_endpoints
FROM services s
LEFT JOIN service_endpoints se
    ON se.service_id = s.service_id
WHERE s.service_id = 1
GROUP BY service_name;

ROLLBACK;

-- ============================================================
-- TROUBLESHOOTING REPORT
-- ============================================================

SELECT
    n.namespace_name,
    p.pod_name,
    p.pod_ip,
    p.status,
    nd.node_name,
    CASE
        WHEN p.pod_ip IS NULL
            THEN 'NO_POD_IP'
        WHEN p.status <> 'Running'
            THEN 'POD_NOT_RUNNING'
        WHEN nd.ready IS FALSE
            THEN 'NODE_NOT_READY'
        ELSE 'BASIC_STATE_HEALTHY'
    END AS network_health
FROM pods p
JOIN namespaces n
    ON n.namespace_id = p.namespace_id
LEFT JOIN nodes nd
    ON nd.node_id = p.node_id
ORDER BY n.namespace_name, p.pod_name;

-- ============================================================
-- FINAL NETWORKING STATISTICS
-- ============================================================

SELECT
    (SELECT COUNT(*) FROM pods) AS total_pods,
    (SELECT COUNT(*) FROM services) AS total_services,
    (SELECT COUNT(*) FROM network_policies) AS total_policies,
    (SELECT COUNT(*) FROM ingress_resources) AS ingress_resources,
    (SELECT COUNT(*) FROM network_connections) AS total_connections,
    (
        SELECT COUNT(*)
        FROM network_connections
        WHERE status = 'Allowed'
    ) AS allowed_connections,
    (
        SELECT COUNT(*)
        FROM network_connections
        WHERE status = 'Denied'
    ) AS denied_connections;

COMMIT;
