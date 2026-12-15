#!/usr/bin/env python3
"""
DevOps Fundamentals: Lifecycle Readiness and Feedback Simulator.

Models:
- DevOps culture and collaboration
- Continuous integration and automation
- Testing and security gates
- Continuous delivery and deployment
- Operational monitoring
- Feedback loops and continuous improvement
"""

import argparse
import json
import re
import sys
from dataclasses import dataclass, asdict
from typing import Any


@dataclass
class DevOpsChange:
    change_id: str
    service: str
    owner: str
    reviewer: str
    build_passed: bool
    tests_passed: bool
    security_passed: bool
    approved: bool
    deployment_healthy: bool
    feedback_count: int


def validate_change(change: DevOpsChange) -> None:
    """Validate all input fields before processing."""

    if not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", change.change_id):
        raise ValueError("Invalid change ID.")

    if not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", change.service):
        raise ValueError("Invalid service name.")

    for field_name, value in (
        ("owner", change.owner),
        ("reviewer", change.reviewer),
    ):
        if not value.strip() or len(value) > 100:
            raise ValueError(f"Invalid {field_name}.")

    if change.feedback_count < 0 or change.feedback_count > 1_000_000:
        raise ValueError("Feedback count must be between 0 and 1000000.")

    if change.owner.strip().casefold() == change.reviewer.strip().casefold():
        raise ValueError("Independent review is required. Owner and reviewer must differ.")


def evaluate_change(change: DevOpsChange) -> dict[str, Any]:
    """Evaluate the change against the DevOps lifecycle gates."""

    validate_change(change)

    lifecycle = {
        "plan": "COMPLETED",
        "code": "COMPLETED",
        "build": "PASSED" if change.build_passed else "FAILED",
        "test": "PASSED" if change.tests_passed else "FAILED",
        "security": "PASSED" if change.security_passed else "FAILED",
        "review": "APPROVED" if change.approved else "PENDING",
        "release": "PENDING",
        "deploy": "PENDING",
        "operate": "PENDING",
        "monitor": "PENDING",
    }

    blockers = []

    checks = {
        "build": change.build_passed,
        "tests": change.tests_passed,
        "security": change.security_passed,
        "approval": change.approved,
    }

    for check, passed in checks.items():
        if not passed:
            blockers.append(f"{check} gate failed or incomplete")

    deployment_status = "BLOCKED"
    feedback_action = "No feedback items reported."
    improvement_required = change.feedback_count > 0

    if not blockers:
        lifecycle["release"] = "READY"

        if change.deployment_healthy:
            deployment_status = "SUCCESS"
            lifecycle["deploy"] = "COMPLETED"
            lifecycle["operate"] = "ACTIVE"
            lifecycle["monitor"] = "HEALTHY"
        else:
            deployment_status = "ROLLED_BACK"
            lifecycle["deploy"] = "ROLLED_BACK"
            lifecycle["operate"] = "PREVIOUS VERSION ACTIVE"
            lifecycle["monitor"] = "UNHEALTHY"
            blockers.append("Deployment health check failed.")

    if improvement_required:
        feedback_action = (
            f"{change.feedback_count} feedback item(s) require "
            "analysis and prioritization."
        )

    if deployment_status == "SUCCESS":
        overall_status = "SUCCESS"
    elif deployment_status == "ROLLED_BACK":
        overall_status = "ROLLBACK_REQUIRED"
    else:
        overall_status = "BLOCKED"

    return {
        "change": {
            "change_id": change.change_id,
            "service": change.service,
            "owner": change.owner,
            "reviewer": change.reviewer,
        },
        "devops_lifecycle": lifecycle,
        "collaboration": {
            "independent_review": True,
            "owner": change.owner,
            "reviewer": change.reviewer,
        },
        "automation": {
            "build": change.build_passed,
            "testing": change.tests_passed,
            "security_scanning": change.security_passed,
            "automated_deployment_health_check": change.deployment_healthy,
        },
        "deployment_status": deployment_status,
        "overall_status": overall_status,
        "feedback_loop": {
            "feedback_count": change.feedback_count,
            "improvement_required": improvement_required,
            "action": feedback_action,
        },
        "blockers": blockers,
        "next_action": (
            "Continue monitoring and collect operational feedback."
            if deployment_status == "SUCCESS"
            else "Investigate failures, resolve blockers, and repeat the lifecycle."
        ),
    }


def parse_bool(value: str) -> bool:
    normalized = value.strip().lower()

    if normalized in {"true", "1", "yes"}:
        return True

    if normalized in {"false", "0", "no"}:
        return False

    raise argparse.ArgumentTypeError(
        "Boolean values must be true/false, yes/no, or 1/0."
    )


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Evaluate a DevOps software delivery lifecycle."
    )

    parser.add_argument("--change-id", required=True)
    parser.add_argument("--service", required=True)
    parser.add_argument("--owner", required=True)
    parser.add_argument("--reviewer", required=True)
    parser.add_argument("--build", type=parse_bool, required=True)
    parser.add_argument("--tests", type=parse_bool, required=True)
    parser.add_argument("--security", type=parse_bool, required=True)
    parser.add_argument("--approved", type=parse_bool, required=True)
    parser.add_argument("--healthy", type=parse_bool, required=True)
    parser.add_argument("--feedback", type=int, default=0)

    args = parser.parse_args()

    try:
        change = DevOpsChange(
            change_id=args.change_id,
            service=args.service,
            owner=args.owner,
            reviewer=args.reviewer,
            build_passed=args.build,
            tests_passed=args.tests,
            security_passed=args.security,
            approved=args.approved,
            deployment_healthy=args.healthy,
            feedback_count=args.feedback,
        )

        result = evaluate_change(change)
        print(json.dumps(result, indent=4))
        return 0

    except ValueError as error:
        print(
            json.dumps({"error": str(error)}, indent=4),
            file=sys.stderr,
        )
        return 1


if __name__ == "__main__":
    sys.exit(main())
