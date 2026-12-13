/*
 * Infrastructure Testing and Policy-as-Code Validator.
 *
 * PostgreSQL 14+
 *
 * Provides:
 * 1. Infrastructure resource storage.
 * 2. Policy configuration.
 * 3. Automated validation.
 * 4. Security findings.
 * 5. Compliance reporting.
 */

CREATE SCHEMA IF NOT EXISTS infrastructure_security;

SET search_path TO infrastructure_security, public;


-- ============================================================
-- 1. INFRASTRUCTURE RESOURCE TABLE
-- ============================================================

CREATE TABLE IF NOT EXISTS infrastructure_resources (
    resource_id TEXT PRIMARY KEY,
    resource_type TEXT NOT NULL,
    environment TEXT NOT NULL,
    owner TEXT NOT NULL,
    public_access BOOLEAN NOT NULL,
    encryption_enabled BOOLEAN NOT NULL,
    open_ports JSONB NOT NULL DEFAULT '[]'::JSONB,
    tags JSONB NOT NULL DEFAULT '{}'::JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_resource_type CHECK (
        resource_type IN (
            'compute',
            'database',
            'storage',
            'network'
        )
    ),

    CONSTRAINT valid_environment CHECK (
        environment IN (
            'development',
            'staging',
            'production'
        )
    ),

    CONSTRAINT valid_resource_id CHECK (
        LENGTH(BTRIM(resource_id)) > 0
    ),

    CONSTRAINT valid_owner CHECK (
        LENGTH(BTRIM(owner)) > 0
    ),

    CONSTRAINT valid_open_ports_array CHECK (
        jsonb_typeof(open_ports) = 'array'
    ),

    CONSTRAINT valid_tags_object CHECK (
        jsonb_typeof(tags) = 'object'
    )
);


-- ============================================================
-- 2. POLICY CONFIGURATION TABLE
-- ============================================================

CREATE TABLE IF NOT EXISTS infrastructure_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    policy_code TEXT NOT NULL UNIQUE,
    description TEXT NOT NULL,
    severity TEXT NOT NULL DEFAULT 'ERROR',
    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT valid_policy_severity CHECK (
        severity IN ('ERROR', 'WARNING')
    )
);


INSERT INTO infrastructure_policies (
    policy_code,
    description,
    severity
)
VALUES
(
    'REQUIRED_TAGS',
    'Resources must contain owner and environment tags.',
    'ERROR'
),
(
    'VALID_ENVIRONMENT',
    'Environment must be development, staging, or production.',
    'ERROR'
),
(
    'PUBLIC_RESOURCE_EXPOSURE',
    'Database and storage resources cannot be publicly accessible.',
    'ERROR'
),
(
    'PUBLIC_PRODUCTION_RESOURCE',
    'Production resources cannot be publicly accessible.',
    'ERROR'
),
(
    'ENCRYPTION_REQUIRED',
    'Database and storage resources must enable encryption.',
    'ERROR'
),
(
    'ADMIN_PORT_EXPOSED',
    'Administrative ports 22 and 3389 must not be exposed.',
    'ERROR'
),
(
    'UNAPPROVED_PORT',
    'Ports other than 80 and 443 require security approval.',
    'WARNING'
),
(
    'DUPLICATE_PORT',
    'Duplicate network ports are discouraged.',
    'WARNING'
)
ON CONFLICT (policy_code) DO UPDATE
SET
    description = EXCLUDED.description,
    severity = EXCLUDED.severity;


-- ============================================================
-- 3. VALIDATION FINDINGS TABLE
-- ============================================================

CREATE TABLE IF NOT EXISTS infrastructure_findings (
    finding_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    resource_id TEXT NOT NULL,
    policy_code TEXT NOT NULL,
    severity TEXT NOT NULL,
    message TEXT NOT NULL,
    detected_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_finding_severity CHECK (
        severity IN ('ERROR', 'WARNING')
    )
);


CREATE INDEX IF NOT EXISTS idx_findings_resource
ON infrastructure_findings(resource_id);

CREATE INDEX IF NOT EXISTS idx_findings_severity
ON infrastructure_findings(severity);

CREATE INDEX IF NOT EXISTS idx_findings_detected
ON infrastructure_findings(detected_at DESC);


-- ============================================================
-- 4. AUTOMATED VALIDATION FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION validate_infrastructure(
    p_resources JSONB
)
RETURNS TABLE (
    resource_id TEXT,
    policy_code TEXT,
    severity TEXT,
    message TEXT
)
LANGUAGE plpgsql
AS $function$
DECLARE
    resource JSONB;
    resource_tags JSONB;
    resource_ports JSONB;

    v_id TEXT;
    v_type TEXT;
    v_environment TEXT;

    v_public_access BOOLEAN;
    v_encryption BOOLEAN;

    v_port JSONB;
    v_port_number INTEGER;

    v_seen_ports INTEGER[];
    v_index INTEGER := 0;

    v_errors INTEGER := 0;
    v_resource_count INTEGER;
BEGIN

    IF p_resources IS NULL
       OR jsonb_typeof(p_resources) <> 'array' THEN
        RAISE EXCEPTION
            'Input must be a JSON array of infrastructure resources.';
    END IF;

    v_resource_count := jsonb_array_length(p_resources);

    IF v_resource_count > 10000 THEN
        RAISE EXCEPTION
            'Maximum supported resources: 10000.';
    END IF;

    FOR resource IN
        SELECT value
        FROM jsonb_array_elements(p_resources)
    LOOP
        v_index := v_index + 1;

        v_id := COALESCE(
            NULLIF(BTRIM(resource->>'id'), ''),
            'index-' || (v_index - 1)::TEXT
        );

        IF jsonb_typeof(resource) <> 'object' THEN
            resource_id := v_id;
            policy_code := 'INVALID_RESOURCE';
            severity := 'ERROR';
            message := 'Resource must be a JSON object.';
            RETURN NEXT;
            CONTINUE;
        END IF;

        v_type := resource->>'type';

        IF v_type IS NULL OR
           v_type NOT IN (
               'compute',
               'database',
               'storage',
               'network'
           ) THEN

            resource_id := v_id;
            policy_code := 'INVALID_RESOURCE_TYPE';
            severity := 'ERROR';
            message := 'Unsupported infrastructure resource type.';
            RETURN NEXT;
            CONTINUE;
        END IF;

        v_errors := 0;

        -- Required tags.

        resource_tags := resource->'tags';

        IF resource_tags IS NULL OR
           jsonb_typeof(resource_tags) <> 'object' THEN

            resource_id := v_id;
            policy_code := 'INVALID_TAGS';
            severity := 'ERROR';
            message := 'Tags must be a JSON object.';
            RETURN NEXT;

            resource_tags := '{}'::JSONB;
        END IF;

        IF NULLIF(BTRIM(resource_tags->>'owner'), '') IS NULL THEN
            resource_id := v_id;
            policy_code := 'MISSING_REQUIRED_TAG';
            severity := 'ERROR';
            message := 'Required tag owner is missing or empty.';
            RETURN NEXT;
        END IF;

        IF NULLIF(
            BTRIM(resource_tags->>'environment'),
            ''
        ) IS NULL THEN

            resource_id := v_id;
            policy_code := 'MISSING_REQUIRED_TAG';
            severity := 'ERROR';
            message := 'Required tag environment is missing or empty.';
            RETURN NEXT;
        END IF;

        v_environment := resource_tags->>'environment';

        IF v_environment IS NOT NULL AND
           BTRIM(v_environment) <> '' AND
           v_environment NOT IN (
               'development',
               'staging',
               'production'
           ) THEN

            resource_id := v_id;
            policy_code := 'INVALID_ENVIRONMENT';
            severity := 'ERROR';
            message := 'Environment must be development, staging, or production.';
            RETURN NEXT;
        END IF;

        -- Public access validation.

        IF jsonb_typeof(resource->'public_access') <> 'boolean'
           OR resource->'public_access' IS NULL THEN

            resource_id := v_id;
            policy_code := 'INVALID_PUBLIC_ACCESS';
            severity := 'ERROR';
            message := 'public_access must be a boolean.';
            RETURN NEXT;

        ELSE

            v_public_access :=
                (resource->>'public_access')::BOOLEAN;

            IF v_public_access AND
               v_type IN ('database', 'storage') THEN

                resource_id := v_id;
                policy_code := 'PUBLIC_RESOURCE_EXPOSURE';
                severity := 'ERROR';
                message := 'Database and storage resources must not be publicly accessible.';
                RETURN NEXT;
            END IF;

            IF v_public_access AND
               v_environment = 'production' THEN

                resource_id := v_id;
                policy_code := 'PUBLIC_PRODUCTION_RESOURCE';
                severity := 'ERROR';
                message := 'Production resources must not be publicly accessible.';
                RETURN NEXT;
            END IF;
        END IF;

        -- Encryption validation.

        IF jsonb_typeof(resource->'encryption_enabled') <> 'boolean'
           OR resource->'encryption_enabled' IS NULL THEN

            resource_id := v_id;
            policy_code := 'INVALID_ENCRYPTION_SETTING';
            severity := 'ERROR';
            message := 'encryption_enabled must be a boolean.';
            RETURN NEXT;

        ELSE

            v_encryption :=
                (resource->>'encryption_enabled')::BOOLEAN;

            IF v_type IN ('database', 'storage')
               AND NOT v_encryption THEN

                resource_id := v_id;
                policy_code := 'ENCRYPTION_REQUIRED';
                severity := 'ERROR';
                message := 'Database and storage resources require encryption.';
                RETURN NEXT;
            END IF;
        END IF;

        -- Network port validation.

        resource_ports := resource->'open_ports';

        IF resource_ports IS NULL OR
           jsonb_typeof(resource_ports) <> 'array' THEN

            resource_id := v_id;
            policy_code := 'INVALID_PORT_LIST';
            severity := 'ERROR';
            message := 'open_ports must be an array.';
            RETURN NEXT;

            CONTINUE;
        END IF;

        v_seen_ports := ARRAY[]::INTEGER[];

        FOR v_port IN
            SELECT value
            FROM jsonb_array_elements(resource_ports)
        LOOP

            IF jsonb_typeof(v_port) <> 'number' OR
               (v_port::TEXT !~ '^[0-9]+$') THEN

                resource_id := v_id;
                policy_code := 'INVALID_PORT';
                severity := 'ERROR';
                message := 'Network ports must be integers between 1 and 65535.';
                RETURN NEXT;

                CONTINUE;
            END IF;

            v_port_number := (v_port::TEXT)::INTEGER;

            IF v_port_number < 1 OR v_port_number > 65535 THEN
                resource_id := v_id;
                policy_code := 'INVALID_PORT';
                severity := 'ERROR';
                message := 'Network port is outside the valid range.';
                RETURN NEXT;

                CONTINUE;
            END IF;

            IF v_port_number = ANY(v_seen_ports) THEN
                resource_id := v_id;
                policy_code := 'DUPLICATE_PORT';
                severity := 'WARNING';
                message := 'Port ' || v_port_number ||
                           ' appears more than once.';
                RETURN NEXT;

                CONTINUE;
            END IF;

            v_seen_ports := array_append(
                v_seen_ports,
                v_port_number
            );

            IF v_port_number IN (22, 3389) THEN
                resource_id := v_id;
                policy_code := 'ADMIN_PORT_EXPOSED';
                severity := 'ERROR';
                message := 'Administrative port ' ||
                           v_port_number ||
                           ' must not be exposed.';
                RETURN NEXT;

            ELSIF v_port_number NOT IN (80, 443) THEN
                resource_id := v_id;
                policy_code := 'UNAPPROVED_PORT';
                severity := 'WARNING';
                message := 'Port ' || v_port_number ||
                           ' requires explicit security approval.';
                RETURN NEXT;
            END IF;
        END LOOP;

    END LOOP;

END;
$function$;


-- ============================================================
-- 5. VALIDATE STORED INFRASTRUCTURE
-- ============================================================

CREATE OR REPLACE FUNCTION run_infrastructure_audit()
RETURNS TABLE (
    resource_id TEXT,
    policy_code TEXT,
    severity TEXT,
    message TEXT
)
LANGUAGE plpgsql
AS $function$
DECLARE
    resource_record RECORD;
    resource_document JSONB;
    finding RECORD;
BEGIN

    FOR resource_record IN
        SELECT *
        FROM infrastructure_resources
        ORDER BY resource_id
    LOOP

        resource_document := jsonb_build_object(
            'id', resource_record.resource_id,
            'type', resource_record.resource_type,
            'tags', resource_record.tags,
            'public_access', resource_record.public_access,
            'encryption_enabled', resource_record.encryption_enabled,
            'open_ports', resource_record.open_ports
        );

        FOR finding IN
            SELECT *
            FROM validate_infrastructure(
                jsonb_build_array(resource_document)
            )
        LOOP

            IF EXISTS (
                SELECT 1
                FROM infrastructure_policies p
                WHERE p.policy_code = finding.policy_code
                  AND p.enabled = TRUE
            ) THEN

                INSERT INTO infrastructure_findings (
                    resource_id,
                    policy_code,
                    severity,
                    message
                )
                SELECT
                    finding.resource_id,
                    finding.policy_code,
                    p.severity,
                    finding.message
                FROM infrastructure_policies p
                WHERE p.policy_code = finding.policy_code
                  AND p.enabled = TRUE;

                resource_id := finding.resource_id;
                policy_code := finding.policy_code;
                severity := finding.severity;
                message := finding.message;

                RETURN NEXT;
            END IF;

        END LOOP;

    END LOOP;

END;
$function$;


-- ============================================================
-- 6. COMPLIANCE SUMMARY VIEW
-- ============================================================

CREATE OR REPLACE VIEW infrastructure_compliance_summary AS
SELECT
    COUNT(*) AS total_resources,

    COUNT(*) FILTER (
        WHERE NOT EXISTS (
            SELECT 1
            FROM infrastructure_findings f
            WHERE f.resource_id = r.resource_id
              AND f.severity = 'ERROR'
        )
    ) AS compliant_resources,

    COUNT(*) FILTER (
        WHERE EXISTS (
            SELECT 1
            FROM infrastructure_findings f
            WHERE f.resource_id = r.resource_id
              AND f.severity = 'ERROR'
        )
    ) AS non_compliant_resources

FROM infrastructure_resources r;


-- ============================================================
-- 7. SECURITY FINDINGS REPORT
-- ============================================================

CREATE OR REPLACE VIEW infrastructure_security_report AS
SELECT
    resource_id,
    policy_code,
    severity,
    message,
    detected_at
FROM infrastructure_findings
ORDER BY
    CASE severity
        WHEN 'ERROR' THEN 1
        WHEN 'WARNING' THEN 2
    END,
    detected_at DESC;


-- ============================================================
-- 8. EXAMPLE VALIDATION
-- ============================================================

SELECT *
FROM validate_infrastructure(
    '[
        {
            "id": "compute-001",
            "type": "compute",
            "tags": {
                "owner": "security-team",
                "environment": "production"
            },
            "public_access": false,
            "encryption_enabled": true,
            "open_ports": [443]
        },
        {
            "id": "database-001",
            "type": "database",
            "tags": {
                "owner": "database-team",
                "environment": "production"
            },
            "public_access": true,
            "encryption_enabled": false,
            "open_ports": [5432, 22]
        },
        {
            "id": "storage-001",
            "type": "storage",
            "tags": {
                "owner": "storage-team",
                "environment": "development"
            },
            "public_access": false,
            "encryption_enabled": true,
            "open_ports": []
        }
    ]'::JSONB
);


-- Run an audit against stored resources:
-- SELECT * FROM run_infrastructure_audit();

-- View compliance summary:
-- SELECT * FROM infrastructure_compliance_summary;

-- View security findings:
-- SELECT * FROM infrastructure_security_report;
