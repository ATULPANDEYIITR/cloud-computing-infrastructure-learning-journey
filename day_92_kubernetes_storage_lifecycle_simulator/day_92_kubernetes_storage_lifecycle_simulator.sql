-- ============================================================
-- KUBERNETES STORAGE MANAGEMENT DATABASE
-- PostgreSQL 15+
--
-- Models:
-- StorageClasses, PersistentVolumes, PersistentVolumeClaims,
-- StatefulSets, StatefulSet replicas, volume bindings,
-- provisioning, expansion, reclaim policies, and events.
--
-- The database represents a storage control-plane inventory.
-- It does not directly provision physical storage or replace
-- Kubernetes API server controllers and CSI drivers.
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS kubernetes_storage;

SET search_path TO kubernetes_storage, public;

-- ------------------------------------------------------------
-- 1. ENUM TYPES
-- ------------------------------------------------------------

CREATE TYPE volume_phase AS ENUM (
    'Available',
    'Bound',
    'Released',
    'Failed'
);

CREATE TYPE claim_phase AS ENUM (
    'Pending',
    'Bound',
    'Lost'
);

CREATE TYPE reclaim_policy AS ENUM (
    'Retain',
    'Delete'
);

CREATE TYPE binding_mode AS ENUM (
    'Immediate',
    'WaitForFirstConsumer'
);

CREATE TYPE provisioning_mode AS ENUM (
    'Static',
    'Dynamic'
);

CREATE TYPE statefulset_phase AS ENUM (
    'Pending',
    'Running',
    'Failed'
);

CREATE TYPE storage_event_type AS ENUM (
    'StorageClassCreated',
    'VolumeCreated',
    'ClaimCreated',
    'ProvisioningStarted',
    'ProvisioningCompleted',
    'VolumeBound',
    'VolumeExpanded',
    'ClaimDeleted',
    'VolumeRetained',
    'VolumeDeleted',
    'StatefulSetCreated',
    'StatefulSetDeleted',
    'ProvisioningFailed'
);

-- ------------------------------------------------------------
-- 2. STORAGE CLASSES
-- ------------------------------------------------------------

CREATE TABLE storage_classes (
    storage_class_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    name VARCHAR(253) NOT NULL UNIQUE,

    provisioner VARCHAR(255) NOT NULL,

    reclaim_policy reclaim_policy NOT NULL DEFAULT 'Delete',

    binding_mode binding_mode NOT NULL DEFAULT 'Immediate',

    allow_expansion BOOLEAN NOT NULL DEFAULT FALSE,

    parameters JSONB NOT NULL DEFAULT '{}'::jsonb,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT storage_class_name_valid
        CHECK (name ~ '^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$'),

    CONSTRAINT provisioner_not_empty
        CHECK (length(trim(provisioner)) > 0),

    CONSTRAINT parameters_object
        CHECK (jsonb_typeof(parameters) = 'object')
);

-- ------------------------------------------------------------
-- 3. NAMESPACES
-- ------------------------------------------------------------

CREATE TABLE namespaces (
    namespace_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    name VARCHAR(63) NOT NULL UNIQUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT namespace_name_valid
        CHECK (name ~ '^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$')
);

-- ------------------------------------------------------------
-- 4. PERSISTENT VOLUMES
-- ------------------------------------------------------------

CREATE TABLE persistent_volumes (
    pv_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    name VARCHAR(253) NOT NULL UNIQUE,

    capacity_gi INTEGER NOT NULL,

    access_modes TEXT[] NOT NULL,

    storage_class_id BIGINT NOT NULL
        REFERENCES storage_classes(storage_class_id),

    reclaim_policy reclaim_policy NOT NULL,

    phase volume_phase NOT NULL DEFAULT 'Available',

    volume_handle VARCHAR(255) UNIQUE,

    claim_id BIGINT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pv_capacity_positive
        CHECK (capacity_gi > 0),

    CONSTRAINT pv_access_modes_nonempty
        CHECK (cardinality(access_modes) > 0),

    CONSTRAINT pv_access_modes_valid
        CHECK (
            access_modes <@ ARRAY[
                'ReadWriteOnce',
                'ReadOnlyMany',
                'ReadWriteMany',
                'ReadWriteOncePod'
            ]::TEXT[]
        ),

    CONSTRAINT pv_name_valid
        CHECK (name ~ '^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$')
);

-- ------------------------------------------------------------
-- 5. PERSISTENT VOLUME CLAIMS
-- ------------------------------------------------------------

CREATE TABLE persistent_volume_claims (
    claim_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    name VARCHAR(253) NOT NULL,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id),

    requested_gi INTEGER NOT NULL,

    access_modes TEXT[] NOT NULL,

    storage_class_id BIGINT
        REFERENCES storage_classes(storage_class_id),

    pv_id BIGINT UNIQUE
        REFERENCES persistent_volumes(pv_id),

    phase claim_phase NOT NULL DEFAULT 'Pending',

    provisioning_mode provisioning_mode NOT NULL DEFAULT 'Dynamic',

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pvc_capacity_positive
        CHECK (requested_gi > 0),

    CONSTRAINT pvc_access_modes_nonempty
        CHECK (cardinality(access_modes) > 0),

    CONSTRAINT pvc_access_modes_valid
        CHECK (
            access_modes <@ ARRAY[
                'ReadWriteOnce',
                'ReadOnlyMany',
                'ReadWriteMany',
                'ReadWriteOncePod'
            ]::TEXT[]
        ),

    CONSTRAINT pvc_name_valid
        CHECK (name ~ '^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$'),

    CONSTRAINT pvc_namespace_name_unique
        UNIQUE(namespace_id, name),

    CONSTRAINT pvc_binding_consistency
        CHECK (
            (phase = 'Bound' AND pv_id IS NOT NULL)
            OR
            (phase <> 'Bound' AND pv_id IS NULL)
        )
);

ALTER TABLE persistent_volumes
ADD CONSTRAINT pv_claim_fk
FOREIGN KEY (claim_id)
REFERENCES persistent_volume_claims(claim_id)
DEFERRABLE INITIALLY DEFERRED;

-- ------------------------------------------------------------
-- 6. STATEFULSETS
-- ------------------------------------------------------------

CREATE TABLE stateful_sets (
    stateful_set_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    name VARCHAR(253) NOT NULL,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id),

    desired_replicas INTEGER NOT NULL,

    ready_replicas INTEGER NOT NULL DEFAULT 0,

    phase statefulset_phase NOT NULL DEFAULT 'Pending',

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT stateful_set_replica_range
        CHECK (
            desired_replicas BETWEEN 0 AND 1000
            AND ready_replicas BETWEEN 0 AND desired_replicas
        ),

    CONSTRAINT stateful_set_namespace_name_unique
        UNIQUE(namespace_id, name)
);

-- ------------------------------------------------------------
-- 7. VOLUME CLAIM TEMPLATES
-- ------------------------------------------------------------

CREATE TABLE volume_claim_templates (
    template_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    stateful_set_id BIGINT NOT NULL
        REFERENCES stateful_sets(stateful_set_id)
        ON DELETE CASCADE,

    template_name VARCHAR(253) NOT NULL,

    requested_gi INTEGER NOT NULL,

    access_modes TEXT[] NOT NULL,

    storage_class_id BIGINT
        REFERENCES storage_classes(storage_class_id),

    CONSTRAINT template_capacity_positive
        CHECK (requested_gi > 0),

    CONSTRAINT template_access_modes_nonempty
        CHECK (cardinality(access_modes) > 0),

    CONSTRAINT template_unique
        UNIQUE(stateful_set_id, template_name)
);

-- ------------------------------------------------------------
-- 8. STATEFULSET REPLICAS
-- ------------------------------------------------------------

CREATE TABLE stateful_set_replicas (
    replica_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    stateful_set_id BIGINT NOT NULL
        REFERENCES stateful_sets(stateful_set_id)
        ON DELETE CASCADE,

    ordinal INTEGER NOT NULL,

    pod_name VARCHAR(253) NOT NULL,

    phase VARCHAR(30) NOT NULL DEFAULT 'Pending',

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT ordinal_nonnegative
        CHECK (ordinal >= 0),

    CONSTRAINT replica_phase_valid
        CHECK (phase IN ('Pending', 'Running', 'Failed', 'Terminating')),

    CONSTRAINT replica_ordinal_unique
        UNIQUE(stateful_set_id, ordinal),

    CONSTRAINT replica_pod_name_unique
        UNIQUE(pod_name)
);

-- ------------------------------------------------------------
-- 9. PVC OWNERSHIP BY STATEFULSET REPLICAS
-- ------------------------------------------------------------

CREATE TABLE replica_volume_claims (
    replica_id BIGINT NOT NULL
        REFERENCES stateful_set_replicas(replica_id)
        ON DELETE CASCADE,

    claim_id BIGINT NOT NULL
        REFERENCES persistent_volume_claims(claim_id),

    template_id BIGINT NOT NULL
        REFERENCES volume_claim_templates(template_id),

    PRIMARY KEY(replica_id, claim_id),

    CONSTRAINT one_template_claim_per_replica
        UNIQUE(replica_id, template_id)
);

-- ------------------------------------------------------------
-- 10. STORAGE EVENTS
-- ------------------------------------------------------------

CREATE TABLE storage_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    event_type storage_event_type NOT NULL,

    resource_type VARCHAR(50) NOT NULL,

    resource_identifier VARCHAR(300) NOT NULL,

    message TEXT NOT NULL,

    details JSONB NOT NULL DEFAULT '{}'::jsonb,

    occurred_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- ------------------------------------------------------------
-- 11. INDEXES
-- ------------------------------------------------------------

CREATE INDEX idx_pv_available_capacity
ON persistent_volumes(
    storage_class_id,
    capacity_gi
)
WHERE phase = 'Available';

CREATE INDEX idx_pvc_namespace_phase
ON persistent_volume_claims(
    namespace_id,
    phase
);

CREATE INDEX idx_pvc_storage_class
ON persistent_volume_claims(storage_class_id);

CREATE INDEX idx_stateful_set_namespace
ON stateful_sets(namespace_id);

CREATE INDEX idx_replica_stateful_set_phase
ON stateful_set_replicas(
    stateful_set_id,
    phase
);

CREATE INDEX idx_storage_events_time
ON storage_events(occurred_at DESC);

CREATE INDEX idx_storage_events_resource
ON storage_events(resource_type, resource_identifier);

-- ------------------------------------------------------------
-- 12. EVENT LOGGING FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION log_storage_event(
    p_event_type storage_event_type,
    p_resource_type VARCHAR,
    p_resource_identifier VARCHAR,
    p_message TEXT,
    p_details JSONB DEFAULT '{}'::jsonb
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_event_id BIGINT;
BEGIN
    INSERT INTO storage_events(
        event_type,
        resource_type,
        resource_identifier,
        message,
        details
    )
    VALUES (
        p_event_type,
        p_resource_type,
        p_resource_identifier,
        p_message,
        COALESCE(p_details, '{}'::jsonb)
    )
    RETURNING event_id INTO v_event_id;

    RETURN v_event_id;
END;
$$;

-- ------------------------------------------------------------
-- 13. VOLUME UPDATE TRIGGER
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_volume_binding()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_claim persistent_volume_claims%ROWTYPE;
BEGIN
    IF NEW.phase = 'Bound' THEN

        IF NEW.claim_id IS NULL THEN
            RAISE EXCEPTION
                'A bound PersistentVolume must reference a PVC.';
        END IF;

        SELECT *
        INTO v_claim
        FROM persistent_volume_claims
        WHERE claim_id = NEW.claim_id
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Referenced PVC does not exist.';
        END IF;

        IF v_claim.phase <> 'Bound' THEN
            RAISE EXCEPTION
                'Referenced PVC must be bound.';
        END IF;

        IF v_claim.requested_gi > NEW.capacity_gi THEN
            RAISE EXCEPTION
                'PV capacity is insufficient.';
        END IF;

        IF v_claim.storage_class_id IS DISTINCT FROM
           NEW.storage_class_id THEN
            RAISE EXCEPTION
                'StorageClass mismatch.';
        END IF;

        IF NOT (
            v_claim.access_modes <@ NEW.access_modes
        ) THEN
            RAISE EXCEPTION
                'Access mode mismatch.';
        END IF;
    END IF;

    NEW.updated_at = CURRENT_TIMESTAMP;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_volume_binding
BEFORE INSERT OR UPDATE
ON persistent_volumes
FOR EACH ROW
EXECUTE FUNCTION validate_volume_binding();

-- ------------------------------------------------------------
-- 14. PVC VALIDATION TRIGGER
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_claim_binding()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_volume persistent_volumes%ROWTYPE;
BEGIN
    IF NEW.phase = 'Bound' THEN

        IF NEW.pv_id IS NULL THEN
            RAISE EXCEPTION
                'Bound PVC requires a PersistentVolume.';
        END IF;

        SELECT *
        INTO v_volume
        FROM persistent_volumes
        WHERE pv_id = NEW.pv_id
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION
                'PersistentVolume does not exist.';
        END IF;

        IF v_volume.phase <> 'Available' THEN
            RAISE EXCEPTION
                'PersistentVolume is not available.';
        END IF;

        IF v_volume.capacity_gi < NEW.requested_gi THEN
            RAISE EXCEPTION
                'Insufficient volume capacity.';
        END IF;

        IF v_volume.storage_class_id IS DISTINCT FROM
           NEW.storage_class_id THEN
            RAISE EXCEPTION
                'StorageClass mismatch.';
        END IF;

        IF NOT (NEW.access_modes <@ v_volume.access_modes) THEN
            RAISE EXCEPTION
                'Access mode mismatch.';
        END IF;
    END IF;

    NEW.updated_at = CURRENT_TIMESTAMP;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_claim_binding
BEFORE INSERT OR UPDATE
ON persistent_volume_claims
FOR EACH ROW
EXECUTE FUNCTION validate_claim_binding();

-- ------------------------------------------------------------
-- 15. CLAIM CREATION FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION create_storage_claim(
    p_name VARCHAR,
    p_namespace VARCHAR,
    p_requested_gi INTEGER,
    p_access_modes TEXT[],
    p_storage_class VARCHAR
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_namespace_id BIGINT;
    v_storage_class_id BIGINT;
    v_claim_id BIGINT;
    v_binding_mode binding_mode;
BEGIN
    IF p_requested_gi <= 0 THEN
        RAISE EXCEPTION 'Requested capacity must be positive.';
    END IF;

    IF cardinality(p_access_modes) = 0 THEN
        RAISE EXCEPTION 'At least one access mode is required.';
    END IF;

    SELECT namespace_id
    INTO v_namespace_id
    FROM namespaces
    WHERE name = p_namespace;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Namespace % does not exist.', p_namespace;
    END IF;

    IF p_storage_class IS NOT NULL THEN
        SELECT storage_class_id, binding_mode
        INTO v_storage_class_id, v_binding_mode
        FROM storage_classes
        WHERE name = p_storage_class;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Unknown StorageClass.';
        END IF;
    END IF;

    INSERT INTO persistent_volume_claims(
        name,
        namespace_id,
        requested_gi,
        access_modes,
        storage_class_id,
        provisioning_mode
    )
    VALUES (
        p_name,
        v_namespace_id,
        p_requested_gi,
        p_access_modes,
        v_storage_class_id,
        CASE
            WHEN p_storage_class IS NULL THEN 'Static'
            ELSE 'Dynamic'
        END
    )
    RETURNING claim_id INTO v_claim_id;

    PERFORM log_storage_event(
        'ClaimCreated',
        'PVC',
        p_namespace || '/' || p_name,
        'PersistentVolumeClaim created'
    );

    RETURN v_claim_id;
END;
$$;

-- ------------------------------------------------------------
-- 16. BINDING AND DYNAMIC PROVISIONING PROCEDURE
-- ------------------------------------------------------------

CREATE OR REPLACE PROCEDURE reconcile_storage_claim(
    p_claim_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_claim persistent_volume_claims%ROWTYPE;
    v_volume persistent_volumes%ROWTYPE;
    v_policy storage_classes%ROWTYPE;
    v_volume_id BIGINT;
    v_volume_name VARCHAR(253);
BEGIN
    SELECT *
    INTO v_claim
    FROM persistent_volume_claims
    WHERE claim_id = p_claim_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'PVC does not exist.';
    END IF;

    IF v_claim.phase <> 'Pending' THEN
        RAISE EXCEPTION 'Only pending claims can be reconciled.';
    END IF;

    -- Select the smallest compatible available volume.
    SELECT *
    INTO v_volume
    FROM persistent_volumes
    WHERE phase = 'Available'
      AND storage_class_id IS NOT DISTINCT FROM
          v_claim.storage_class_id
      AND capacity_gi >= v_claim.requested_gi
      AND v_claim.access_modes <@ access_modes
    ORDER BY capacity_gi ASC, pv_id ASC
    LIMIT 1
    FOR UPDATE SKIP LOCKED;

    IF FOUND THEN
        v_volume_id := v_volume.pv_id;
    ELSE
        IF v_claim.storage_class_id IS NULL THEN
            RAISE EXCEPTION
                'No matching static volume is available.';
        END IF;

        SELECT *
        INTO v_policy
        FROM storage_classes
        WHERE storage_class_id = v_claim.storage_class_id;

        IF v_policy.binding_mode = 'WaitForFirstConsumer' THEN
            RETURN;
        END IF;

        IF v_policy.provisioner = 'kubernetes.io/no-provisioner' THEN
            RAISE EXCEPTION
                'Static provisioning is required.';
        END IF;

        PERFORM log_storage_event(
            'ProvisioningStarted',
            'PVC',
            v_claim.name,
            'Dynamic provisioning started'
        );

        v_volume_name :=
            'dynamic-' || substr(md5(random()::text), 1, 12);

        INSERT INTO persistent_volumes(
            name,
            capacity_gi,
            access_modes,
            storage_class_id,
            reclaim_policy,
            phase
        )
        VALUES (
            v_volume_name,
            v_claim.requested_gi,
            v_claim.access_modes,
            v_claim.storage_class_id,
            v_policy.reclaim_policy,
            'Available'
        )
        RETURNING pv_id INTO v_volume_id;

        PERFORM log_storage_event(
            'ProvisioningCompleted',
            'PV',
            v_volume_name,
            'Dynamic volume created'
        );
    END IF;

    -- The claim and volume are updated in one transaction.
    UPDATE persistent_volume_claims
    SET phase = 'Bound',
        pv_id = v_volume_id
    WHERE claim_id = p_claim_id;

    UPDATE persistent_volumes
    SET phase = 'Bound',
        claim_id = p_claim_id
    WHERE pv_id = v_volume_id;

    PERFORM log_storage_event(
        'VolumeBound',
        'PVC',
        v_claim.name,
        'PersistentVolume successfully bound'
    );
END;
$$;

-- ------------------------------------------------------------
-- 17. VOLUME EXPANSION FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION expand_storage_claim(
    p_claim_id BIGINT,
    p_new_capacity_gi INTEGER
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_claim persistent_volume_claims%ROWTYPE;
    v_policy storage_classes%ROWTYPE;
BEGIN
    IF p_new_capacity_gi <= 0 THEN
        RAISE EXCEPTION 'Capacity must be positive.';
    END IF;

    SELECT *
    INTO v_claim
    FROM persistent_volume_claims
    WHERE claim_id = p_claim_id
    FOR UPDATE;

    IF NOT FOUND OR v_claim.phase <> 'Bound' THEN
        RAISE EXCEPTION 'Only bound claims can be expanded.';
    END IF;

    IF p_new_capacity_gi <= v_claim.requested_gi THEN
        RAISE EXCEPTION
            'New capacity must exceed existing capacity.';
    END IF;

    SELECT *
    INTO v_policy
    FROM storage_classes
    WHERE storage_class_id = v_claim.storage_class_id;

    IF NOT v_policy.allow_expansion THEN
        RAISE EXCEPTION 'StorageClass does not allow expansion.';
    END IF;

    UPDATE persistent_volumes
    SET capacity_gi = p_new_capacity_gi
    WHERE pv_id = v_claim.pv_id
      AND phase = 'Bound';

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Backing volume cannot be expanded.';
    END IF;

    UPDATE persistent_volume_claims
    SET requested_gi = p_new_capacity_gi
    WHERE claim_id = p_claim_id;

    PERFORM log_storage_event(
        'VolumeExpanded',
        'PVC',
        v_claim.name,
        'Storage capacity increased',
        jsonb_build_object(
            'new_capacity_gi',
            p_new_capacity_gi
        )
    );
END;
$$;

-- ------------------------------------------------------------
-- 18. PVC DELETION AND RECLAIM POLICY
-- ------------------------------------------------------------

CREATE OR REPLACE PROCEDURE delete_storage_claim(
    p_claim_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_claim persistent_volume_claims%ROWTYPE;
    v_volume persistent_volumes%ROWTYPE;
BEGIN
    SELECT *
    INTO v_claim
    FROM persistent_volume_claims
    WHERE claim_id = p_claim_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'PVC does not exist.';
    END IF;

    IF v_claim.pv_id IS NOT NULL THEN
        SELECT *
        INTO v_volume
        FROM persistent_volumes
        WHERE pv_id = v_claim.pv_id
        FOR UPDATE;

        IF FOUND THEN
            IF v_volume.reclaim_policy = 'Delete' THEN

                DELETE FROM persistent_volumes
                WHERE pv_id = v_volume.pv_id;

                PERFORM log_storage_event(
                    'VolumeDeleted',
                    'PV',
                    v_volume.name,
                    'PV deleted by reclaim policy'
                );

            ELSE

                UPDATE persistent_volumes
                SET phase = 'Released',
                    claim_id = NULL
                WHERE pv_id = v_volume.pv_id;

                PERFORM log_storage_event(
                    'VolumeRetained',
                    'PV',
                    v_volume.name,
                    'PV retained for manual reclamation'
                );
            END IF;
        END IF;
    END IF;

    DELETE FROM persistent_volume_claims
    WHERE claim_id = p_claim_id;

    PERFORM log_storage_event(
        'ClaimDeleted',
        'PVC',
        v_claim.name,
        'PVC deleted'
    );
END;
$$;

-- ------------------------------------------------------------
-- 19. STATEFULSET CREATION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION create_stateful_set(
    p_name VARCHAR,
    p_namespace VARCHAR,
    p_replicas INTEGER,
    p_requested_gi INTEGER,
    p_storage_class VARCHAR
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_namespace_id BIGINT;
    v_storage_class_id BIGINT;
    v_stateful_set_id BIGINT;
    v_template_id BIGINT;
    v_replica_id BIGINT;
    v_claim_id BIGINT;
    v_ordinal INTEGER;
    v_claim_name VARCHAR(253);
    v_claim_phase claim_phase;
    v_ready INTEGER := 0;
BEGIN
    IF p_replicas < 0 OR p_replicas > 1000 THEN
        RAISE EXCEPTION 'Invalid replica count.';
    END IF;

    IF p_requested_gi <= 0 THEN
        RAISE EXCEPTION 'Invalid requested capacity.';
    END IF;

    SELECT namespace_id
    INTO v_namespace_id
    FROM namespaces
    WHERE name = p_namespace;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Namespace does not exist.';
    END IF;

    SELECT storage_class_id
    INTO v_storage_class_id
    FROM storage_classes
    WHERE name = p_storage_class;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'StorageClass does not exist.';
    END IF;

    INSERT INTO stateful_sets(
        name,
        namespace_id,
        desired_replicas
    )
    VALUES (
        p_name,
        v_namespace_id,
        p_replicas
    )
    RETURNING stateful_set_id INTO v_stateful_set_id;

    INSERT INTO volume_claim_templates(
        stateful_set_id,
        template_name,
        requested_gi,
        access_modes,
        storage_class_id
    )
    VALUES (
        v_stateful_set_id,
        'data',
        p_requested_gi,
        ARRAY['ReadWriteOnce'],
        v_storage_class_id
    )
    RETURNING template_id INTO v_template_id;

    FOR v_ordinal IN 0..p_replicas - 1 LOOP

        v_claim_name := p_name || '-' || v_ordinal;

        INSERT INTO stateful_set_replicas(
            stateful_set_id,
            ordinal,
            pod_name,
            phase
        )
        VALUES (
            v_stateful_set_id,
            v_ordinal,
            p_name || '-' || v_ordinal,
            'Pending'
        )
        RETURNING replica_id INTO v_replica_id;

        v_claim_id := create_storage_claim(
            v_claim_name,
            p_namespace,
            p_requested_gi,
            ARRAY['ReadWriteOnce'],
            p_storage_class
        );

        INSERT INTO replica_volume_claims(
            replica_id,
            claim_id,
            template_id
        )
        VALUES (
            v_replica_id,
            v_claim_id,
            v_template_id
        );

        CALL reconcile_storage_claim(v_claim_id);

        SELECT phase
        INTO v_claim_phase
        FROM persistent_volume_claims
        WHERE claim_id = v_claim_id;

        IF v_claim_phase = 'Bound' THEN
            UPDATE stateful_set_replicas
            SET phase = 'Running'
            WHERE replica_id = v_replica_id;

            v_ready := v_ready + 1;
        END IF;
    END LOOP;

    UPDATE stateful_sets
    SET ready_replicas = v_ready,
        phase = CASE
            WHEN v_ready = p_replicas THEN 'Running'
            ELSE 'Pending'
        END
    WHERE stateful_set_id = v_stateful_set_id;

    PERFORM log_storage_event(
        'StatefulSetCreated',
        'StatefulSet',
        p_namespace || '/' || p_name,
        'StatefulSet and per-replica claims created'
    );

    RETURN v_stateful_set_id;
END;
$$;

-- ------------------------------------------------------------
-- 20. SAMPLE STORAGE CONFIGURATION
-- ------------------------------------------------------------

INSERT INTO namespaces(name)
VALUES
    ('production'),
    ('staging'),
    ('development');

INSERT INTO storage_classes(
    name,
    provisioner,
    reclaim_policy,
    binding_mode,
    allow_expansion,
    parameters
)
VALUES
(
    'fast-ssd',
    'example.csi.storage.k8s.io',
    'Delete',
    'Immediate',
    TRUE,
    '{"type":"ssd","encrypted":"true"}'
),
(
    'retained-storage',
    'example.csi.storage.k8s.io',
    'Retain',
    'WaitForFirstConsumer',
    TRUE,
    '{"type":"standard"}'
),
(
    'static-only',
    'kubernetes.io/no-provisioner',
    'Retain',
    'Immediate',
    FALSE,
    '{"type":"manual"}'
);

-- Static PV inventory.
INSERT INTO persistent_volumes(
    name,
    capacity_gi,
    access_modes,
    storage_class_id,
    reclaim_policy,
    volume_handle
)
SELECT
    'static-pv-01',
    200,
    ARRAY['ReadWriteOnce'],
    storage_class_id,
    'Retain',
    'storage-backend-001'
FROM storage_classes
WHERE name = 'fast-ssd';

INSERT INTO persistent_volumes(
    name,
    capacity_gi,
    access_modes,
    storage_class_id,
    reclaim_policy,
    volume_handle
)
SELECT
    'static-pv-02',
    500,
    ARRAY['ReadWriteMany'],
    storage_class_id,
    'Retain',
    'storage-backend-002'
FROM storage_classes
WHERE name = 'static-only';

-- ------------------------------------------------------------
-- 21. VALID STATIC CLAIM
-- ------------------------------------------------------------

DO $$
DECLARE
    v_claim_id BIGINT;
BEGIN
    v_claim_id := create_storage_claim(
        'database-backup',
        'production',
        100,
        ARRAY['ReadWriteOnce'],
        'fast-ssd'
    );

    CALL reconcile_storage_claim(v_claim_id);
END;
$$;

-- ------------------------------------------------------------
-- 22. DYNAMIC PROVISIONING
-- ------------------------------------------------------------

DO $$
DECLARE
    v_claim_id BIGINT;
BEGIN
    v_claim_id := create_storage_claim(
        'application-data',
        'staging',
        50,
        ARRAY['ReadWriteOnce'],
        'fast-ssd'
    );

    CALL reconcile_storage_claim(v_claim_id);
END;
$$;

-- ------------------------------------------------------------
-- 23. STATEFULSET WITH THREE DATABASE REPLICAS
-- ------------------------------------------------------------

SELECT create_stateful_set(
    'postgres',
    'production',
    3,
    50,
    'fast-ssd'
);

-- Expected claims:
-- production/postgres-0
-- production/postgres-1
-- production/postgres-2

-- Each replica receives a distinct PVC and backing PV.

-- ------------------------------------------------------------
-- 24. EXPANSION DEMONSTRATION
-- ------------------------------------------------------------

DO $$
DECLARE
    v_claim_id BIGINT;
BEGIN
    SELECT pvc.claim_id
    INTO v_claim_id
    FROM persistent_volume_claims pvc
    JOIN namespaces ns
        ON ns.namespace_id = pvc.namespace_id
    WHERE ns.name = 'production'
      AND pvc.name = 'postgres-0';

    PERFORM expand_storage_claim(v_claim_id, 100);
END;
$$;

-- ------------------------------------------------------------
-- 25. ELIGIBILITY VIEW
-- ------------------------------------------------------------

CREATE OR REPLACE VIEW claim_eligibility AS
SELECT
    pvc.claim_id,
    ns.name AS namespace,
    pvc.name AS claim_name,
    pvc.requested_gi,
    pvc.phase,
    sc.name AS storage_class,
    CASE
        WHEN pvc.phase = 'Bound' THEN 'Bound'
        WHEN sc.storage_class_id IS NULL THEN 'Missing StorageClass'
        WHEN EXISTS (
            SELECT 1
            FROM persistent_volumes pv
            WHERE pv.phase = 'Available'
              AND pv.storage_class_id = pvc.storage_class_id
              AND pv.capacity_gi >= pvc.requested_gi
              AND pvc.access_modes <@ pv.access_modes
        ) THEN 'Static Volume Available'
        WHEN sc.provisioner <> 'kubernetes.io/no-provisioner'
             AND sc.binding_mode = 'Immediate'
            THEN 'Dynamic Provisioning Eligible'
        WHEN sc.binding_mode = 'WaitForFirstConsumer'
            THEN 'Awaiting Consumer'
        ELSE 'Provisioning Not Eligible'
    END AS eligibility
FROM persistent_volume_claims pvc
JOIN namespaces ns
    ON ns.namespace_id = pvc.namespace_id
LEFT JOIN storage_classes sc
    ON sc.storage_class_id = pvc.storage_class_id;

-- ------------------------------------------------------------
-- 26. CAPACITY UTILIZATION VIEW
-- ------------------------------------------------------------

CREATE OR REPLACE VIEW storage_capacity_report AS
SELECT
    sc.name AS storage_class,
    COUNT(pv.pv_id) AS volume_count,
    COALESCE(SUM(pv.capacity_gi), 0) AS total_capacity_gi,
    COALESCE(
        SUM(
            CASE
                WHEN pv.phase = 'Bound'
                THEN pv.capacity_gi
                ELSE 0
            END
        ),
        0
    ) AS bound_capacity_gi,
    COALESCE(
        SUM(
            CASE
                WHEN pv.phase = 'Available'
                THEN pv.capacity_gi
                ELSE 0
            END
        ),
        0
    ) AS available_capacity_gi
FROM storage_classes sc
LEFT JOIN persistent_volumes pv
    ON pv.storage_class_id = sc.storage_class_id
GROUP BY sc.storage_class_id, sc.name;

-- ------------------------------------------------------------
-- 27. STATEFULSET HEALTH REPORT
-- ------------------------------------------------------------

CREATE OR REPLACE VIEW statefulset_storage_health AS
SELECT
    ss.name AS stateful_set,
    ns.name AS namespace,
    ss.desired_replicas,
    ss.ready_replicas,
    ss.phase,
    COUNT(rvc.claim_id) AS associated_claims,
    COUNT(*) FILTER (
        WHERE pvc.phase = 'Bound'
    ) AS bound_claims
FROM stateful_sets ss
JOIN namespaces ns
    ON ns.namespace_id = ss.namespace_id
LEFT JOIN stateful_set_replicas replica
    ON replica.stateful_set_id = ss.stateful_set_id
LEFT JOIN replica_volume_claims rvc
    ON rvc.replica_id = replica.replica_id
LEFT JOIN persistent_volume_claims pvc
    ON pvc.claim_id = rvc.claim_id
GROUP BY
    ss.stateful_set_id,
    ss.name,
    ns.name,
    ss.desired_replicas,
    ss.ready_replicas,
    ss.phase;

-- ------------------------------------------------------------
-- 28. RETRIEVAL QUERIES
-- ------------------------------------------------------------

SELECT
    pv.name,
    pv.capacity_gi,
    pv.access_modes,
    pv.phase,
    pv.reclaim_policy,
    sc.name AS storage_class
FROM persistent_volumes pv
JOIN storage_classes sc
    ON sc.storage_class_id = pv.storage_class_id
ORDER BY pv.name;

SELECT
    ns.name AS namespace,
    pvc.name,
    pvc.requested_gi,
    pvc.phase,
    pv.name AS bound_volume
FROM persistent_volume_claims pvc
JOIN namespaces ns
    ON ns.namespace_id = pvc.namespace_id
LEFT JOIN persistent_volumes pv
    ON pv.pv_id = pvc.pv_id
ORDER BY ns.name, pvc.name;

-- ------------------------------------------------------------
-- 29. VALIDATION QUERY
-- ------------------------------------------------------------

SELECT *
FROM claim_eligibility
ORDER BY namespace, claim_name;

-- ------------------------------------------------------------
-- 30. AGGREGATION AND REPORTING
-- ------------------------------------------------------------

SELECT *
FROM storage_capacity_report
ORDER BY storage_class;

SELECT *
FROM statefulset_storage_health
ORDER BY namespace, stateful_set;

SELECT
    phase,
    COUNT(*) AS claim_count,
    SUM(requested_gi) AS requested_capacity_gi
FROM persistent_volume_claims
GROUP BY phase
ORDER BY phase;

-- ------------------------------------------------------------
-- 31. CTE: UNBOUND CLAIMS AND AVAILABLE CAPACITY
-- ------------------------------------------------------------

WITH pending_claims AS (
    SELECT
        pvc.claim_id,
        pvc.name,
        pvc.requested_gi,
        pvc.storage_class_id,
        pvc.access_modes
    FROM persistent_volume_claims pvc
    WHERE pvc.phase = 'Pending'
),
available_capacity AS (
    SELECT
        storage_class_id,
        COUNT(*) AS available_volumes,
        SUM(capacity_gi) AS available_capacity_gi
    FROM persistent_volumes
    WHERE phase = 'Available'
    GROUP BY storage_class_id
)
SELECT
    pending_claims.name,
    pending_claims.requested_gi,
    COALESCE(available_capacity.available_volumes, 0)
        AS available_volumes,
    COALESCE(available_capacity.available_capacity_gi, 0)
        AS available_capacity_gi
FROM pending_claims
LEFT JOIN available_capacity
    ON available_capacity.storage_class_id =
       pending_claims.storage_class_id;

-- ------------------------------------------------------------
-- 32. RECLAIM POLICY REPORT
-- ------------------------------------------------------------

SELECT
    reclaim_policy,
    phase,
    COUNT(*) AS volume_count,
    SUM(capacity_gi) AS capacity_gi
FROM persistent_volumes
GROUP BY reclaim_policy, phase
ORDER BY reclaim_policy, phase;

-- ------------------------------------------------------------
-- 33. EVENT AUDIT
-- ------------------------------------------------------------

SELECT
    event_id,
    event_type,
    resource_type,
    resource_identifier,
    message,
    occurred_at
FROM storage_events
ORDER BY occurred_at DESC, event_id DESC
LIMIT 100;

-- ------------------------------------------------------------
-- 34. INVALID CAPACITY VALIDATION EXAMPLE
-- Expected to fail if executed independently.
-- ------------------------------------------------------------

-- INSERT INTO persistent_volumes(
--     name,
--     capacity_gi,
--     access_modes,
--     storage_class_id,
--     reclaim_policy
-- )
-- VALUES (
--     'invalid-pv',
--     -10,
--     ARRAY['ReadWriteOnce'],
--     1,
--     'Delete'
-- );

-- ------------------------------------------------------------
-- 35. TRANSACTIONAL PVC DELETION EXAMPLE
-- ------------------------------------------------------------

-- Uncomment to execute the operation:
--
-- BEGIN;
-- DO $$
-- DECLARE
--     v_claim_id BIGINT;
-- BEGIN
--     SELECT claim_id
--     INTO v_claim_id
--     FROM persistent_volume_claims
--     WHERE name = 'database-backup';
--
--     CALL delete_storage_claim(v_claim_id);
-- END;
-- $$;
-- COMMIT;

-- ------------------------------------------------------------
-- 36. STATEFULSET DELETION BEHAVIOR
--
-- Removing a StatefulSet does not automatically delete
-- its PVCs. This example deletes the controller record and
-- its replica metadata while preserving PVC records.
-- ------------------------------------------------------------

-- Uncomment to execute:
--
-- BEGIN;
-- DELETE FROM stateful_sets
-- WHERE name = 'postgres'
--   AND namespace_id = (
--       SELECT namespace_id
--       FROM namespaces
--       WHERE name = 'production'
--   );
-- COMMIT;

-- ------------------------------------------------------------
-- 37. FINAL DATABASE INTEGRITY CHECKS
-- ------------------------------------------------------------

DO $$
DECLARE
    v_invalid_bindings BIGINT;
BEGIN
    SELECT COUNT(*)
    INTO v_invalid_bindings
    FROM persistent_volume_claims pvc
    LEFT JOIN persistent_volumes pv
        ON pv.pv_id = pvc.pv_id
    WHERE pvc.phase = 'Bound'
      AND (
          pv.pv_id IS NULL
          OR pv.phase <> 'Bound'
          OR pv.claim_id <> pvc.claim_id
      );

    IF v_invalid_bindings > 0 THEN
        RAISE EXCEPTION
            'Detected % inconsistent volume bindings.',
            v_invalid_bindings;
    END IF;
END;
$$;

COMMIT;
