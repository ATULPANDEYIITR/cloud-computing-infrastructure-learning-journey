/*
===============================================================================
DEVOPS FUNDAMENTALS
PostgreSQL 18 Compatible Implementation
===============================================================================

Purpose:
Evaluate a software change through the DevOps lifecycle.

Demonstrates:
1. Planning and development
2. Collaboration and independent review
3. Automated build and testing
4. Security validation
5. Release management
6. Deployment and rollback
7. Operations and monitoring
8. Continuous feedback and improvement

The script is self-contained and creates its own schema, table, function,
sample record, and evaluation query.
*/

BEGIN;

CREATE SCHEMA IF NOT EXISTS devops_fundamentals;

CREATE TABLE IF NOT EXISTS devops_fundamentals.changes (

    change_id VARCHAR(64) PRIMARY KEY,

    service VARCHAR(64) NOT NULL,

    owner VARCHAR(100) NOT NULL,

    reviewer VARCHAR(100) NOT NULL,

    build_passed BOOLEAN NOT NULL,

    tests_passed BOOLEAN NOT NULL,

    security_passed BOOLEAN NOT NULL,

    approved BOOLEAN NOT NULL,

    deployment_healthy BOOLEAN NOT NULL,

    feedback_count INTEGER NOT NULL DEFAULT 0,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_change_id
        CHECK (change_id ~ '^[A-Za-z0-9_-]{1,64}$'),

    CONSTRAINT valid_service
        CHECK (service ~ '^[A-Za-z0-9_-]{1,64}$'),

    CONSTRAINT valid_owner
        CHECK (
            LENGTH(BTRIM(owner)) BETWEEN 1 AND 100
        ),

    CONSTRAINT valid_reviewer
        CHECK (
            LENGTH(BTRIM(reviewer)) BETWEEN 1 AND 100
        ),

    CONSTRAINT independent_review
        CHECK (LOWER(BTRIM(owner)) <> LOWER(BTRIM(reviewer))),

    CONSTRAINT valid_feedback_count
        CHECK (feedback_count BETWEEN 0 AND 1000000)
);


/*
===============================================================================
FUNCTION: EVALUATE_CHANGE
===============================================================================

Returns a JSONB report describing the change's lifecycle status.

Failed gates prevent release.
Unhealthy deployments trigger rollback.
Feedback items trigger continuous improvement actions.
*/

CREATE OR REPLACE FUNCTION devops_fundamentals.evaluate_change(
    p_change_id VARCHAR(64)
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
AS $function$

DECLARE

    v_change devops_fundamentals.changes%ROWTYPE;

    v_blockers JSONB := '[]'::JSONB;

    v_deployment_status TEXT := 'BLOCKED';

    v_overall_status TEXT := 'BLOCKED';

    v_release_status TEXT := 'PENDING';

    v_deploy_status TEXT := 'PENDING';

    v_operate_status TEXT := 'PENDING';

    v_monitor_status TEXT := 'PENDING';

    v_feedback_action TEXT;

BEGIN

    /*
    Retrieve the requested change.
    */

    SELECT *
    INTO v_change
    FROM devops_fundamentals.changes
    WHERE change_id = p_change_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Change ID % does not exist.',
            p_change_id
            USING ERRCODE = 'P0002';
    END IF;


    /*
    Validate independent review.
    */

    IF LOWER(BTRIM(v_change.owner)) =
       LOWER(BTRIM(v_change.reviewer)) THEN

        RAISE EXCEPTION
            'Independent review is required.';
    END IF;


    /*
    Evaluate automated quality gates.
    */

    IF NOT v_change.build_passed THEN
        v_blockers := v_blockers ||
            JSONB_BUILD_ARRAY('build gate failed or incomplete');
    END IF;

    IF NOT v_change.tests_passed THEN
        v_blockers := v_blockers ||
            JSONB_BUILD_ARRAY('tests gate failed or incomplete');
    END IF;

    IF NOT v_change.security_passed THEN
        v_blockers := v_blockers ||
            JSONB_BUILD_ARRAY('security gate failed or incomplete');
    END IF;

    IF NOT v_change.approved THEN
        v_blockers := v_blockers ||
            JSONB_BUILD_ARRAY('approval gate failed or incomplete');
    END IF;


    /*
    Evaluate release and deployment readiness.
    */

    IF JSONB_ARRAY_LENGTH(v_blockers) = 0 THEN

        v_release_status := 'READY';

        IF v_change.deployment_healthy THEN

            v_deployment_status := 'SUCCESS';
            v_overall_status := 'SUCCESS';

            v_deploy_status := 'COMPLETED';
            v_operate_status := 'ACTIVE';
            v_monitor_status := 'HEALTHY';

        ELSE

            v_deployment_status := 'ROLLED_BACK';
            v_overall_status := 'ROLLBACK_REQUIRED';

            v_deploy_status := 'ROLLED_BACK';
            v_operate_status := 'PREVIOUS VERSION ACTIVE';
            v_monitor_status := 'UNHEALTHY';

            v_blockers := v_blockers ||
                JSONB_BUILD_ARRAY(
                    'Deployment health check failed.'
                );

        END IF;

    END IF;


    /*
    Process operational feedback.
    */

    IF v_change.feedback_count > 0 THEN

        v_feedback_action :=
            v_change.feedback_count ||
            ' feedback item(s) require analysis and prioritization.';

    ELSE

        v_feedback_action := 'No feedback items reported.';

    END IF;


    /*
    Return the lifecycle evaluation.
    */

    RETURN JSONB_BUILD_OBJECT(

        'change',

        JSONB_BUILD_OBJECT(
            'change_id', v_change.change_id,
            'service', v_change.service,
            'owner', v_change.owner,
            'reviewer', v_change.reviewer
        ),

        'devops_lifecycle',

        JSONB_BUILD_OBJECT(
            'plan', 'COMPLETED',
            'code', 'COMPLETED',

            'build',
                CASE
                    WHEN v_change.build_passed
                    THEN 'PASSED'
                    ELSE 'FAILED'
                END,

            'test',
                CASE
                    WHEN v_change.tests_passed
                    THEN 'PASSED'
                    ELSE 'FAILED'
                END,

            'security',
                CASE
                    WHEN v_change.security_passed
                    THEN 'PASSED'
                    ELSE 'FAILED'
                END,

            'review',
                CASE
                    WHEN v_change.approved
                    THEN 'APPROVED'
                    ELSE 'PENDING'
                END,

            'release', v_release_status,
            'deploy', v_deploy_status,
            'operate', v_operate_status,
            'monitor', v_monitor_status
        ),

        'collaboration',

        JSONB_BUILD_OBJECT(
            'independent_review', TRUE,
            'owner', v_change.owner,
            'reviewer', v_change.reviewer
        ),

        'automation',

        JSONB_BUILD_OBJECT(
            'build', v_change.build_passed,
            'testing', v_change.tests_passed,
            'security_scanning', v_change.security_passed,
            'automated_deployment_health_check',
                v_change.deployment_healthy
        ),

        'deployment_status', v_deployment_status,

        'overall_status', v_overall_status,

        'feedback_loop',

        JSONB_BUILD_OBJECT(
            'feedback_count', v_change.feedback_count,

            'improvement_required',
                v_change.feedback_count > 0,

            'action', v_feedback_action
        ),

        'blockers', v_blockers,

        'next_action',

        CASE
            WHEN v_deployment_status = 'SUCCESS'
            THEN
                'Continue monitoring and collect operational feedback.'
            ELSE
                'Investigate failures, resolve blockers, and repeat the lifecycle.'
        END

    );

END;

$function$;


/*
===============================================================================
SAMPLE DATA
===============================================================================
*/

INSERT INTO devops_fundamentals.changes (

    change_id,
    service,
    owner,
    reviewer,
    build_passed,
    tests_passed,
    security_passed,
    approved,
    deployment_healthy,
    feedback_count

)
VALUES (

    'CHG-1001',
    'payment-api',
    'developer-01',
    'reviewer-01',
    TRUE,
    TRUE,
    TRUE,
    TRUE,
    TRUE,
    3

)

ON CONFLICT (change_id)
DO NOTHING;


/*
===============================================================================
EXECUTION
===============================================================================
*/

SELECT
    devops_fundamentals.evaluate_change('CHG-1001')
    AS devops_lifecycle_report;


/*
===============================================================================
ADDITIONAL TEST SCENARIOS
===============================================================================

Failed build:

INSERT INTO devops_fundamentals.changes
VALUES (
    'CHG-1002',
    'inventory-api',
    'developer-02',
    'reviewer-02',
    FALSE,
    TRUE,
    TRUE,
    TRUE,
    TRUE,
    0,
    CURRENT_TIMESTAMP
);

SELECT devops_fundamentals.evaluate_change('CHG-1002');


Unhealthy deployment:

INSERT INTO devops_fundamentals.changes
VALUES (
    'CHG-1003',
    'authentication-api',
    'developer-03',
    'reviewer-03',
    TRUE,
    TRUE,
    TRUE,
    TRUE,
    FALSE,
    2,
    CURRENT_TIMESTAMP
);

SELECT devops_fundamentals.evaluate_change('CHG-1003');


===============================================================================
SECURITY AND ENGINEERING NOTES
===============================================================================

1. Database constraints enforce basic data integrity.
2. Independent review prevents self-approval.
3. Failed quality gates block release.
4. Unhealthy deployment triggers rollback status.
5. JSONB provides structured lifecycle reporting.
6. The evaluation function does not execute deployment commands.
7. Production deployments should use dedicated database roles.
8. Credentials should never be stored in application source code.
9. Production CI/CD systems should maintain immutable audit records.
10. Monitoring should include application metrics, logs, traces,
    availability, and error rates.

===============================================================================
*/

COMMIT;
