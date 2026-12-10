#!/usr/bin/env python3
"""
Configuration Management Engine

Models infrastructure configuration, server settings, desired state,
configuration drift, idempotent execution, dependency ordering, validation,
change auditing, and rollback.

Runtime: Python 3.10+
Dependencies: Python standard library only.
"""

from __future__ import annotations

import argparse
import copy
import hashlib
import json
import logging
import os
import re
import sys
import tempfile
from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path
from typing import Any


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s",
)
logger = logging.getLogger("configuration-manager")


class ConfigurationError(Exception):
    """Base exception for configuration failures."""


class ValidationError(ConfigurationError):
    """Raised when configuration data violates a policy."""


class DependencyError(ConfigurationError):
    """Raised when a resource dependency cannot be satisfied."""


class ApplicationError(ConfigurationError):
    """Raised when applying a resource fails."""


class ResourceType(str, Enum):
    PACKAGE = "package"
    SERVICE = "service"
    FILE = "file"
    SETTING = "setting"


class ResourceStatus(str, Enum):
    PENDING = "pending"
    APPLIED = "applied"
    UNCHANGED = "unchanged"
    FAILED = "failed"
    ROLLED_BACK = "rolled_back"


@dataclass(frozen=True)
class Resource:
    resource_id: str
    resource_type: ResourceType
    name: str
    desired: dict[str, Any]
    dependencies: tuple[str, ...] = ()

    def validate(self) -> None:
        if not re.fullmatch(r"[a-zA-Z0-9_.-]{1,100}", self.resource_id):
            raise ValidationError(f"Invalid resource ID: {self.resource_id}")

        if not self.name or len(self.name) > 200:
            raise ValidationError("Resource name must contain 1-200 characters.")

        if not isinstance(self.desired, dict):
            raise ValidationError("Desired configuration must be an object.")

        if self.resource_id in self.dependencies:
            raise ValidationError("A resource cannot depend on itself.")

        if len(set(self.dependencies)) != len(self.dependencies):
            raise ValidationError("Duplicate dependencies are not allowed.")

        if self.resource_type == ResourceType.PACKAGE:
            version = self.desired.get("version")
            if not isinstance(version, str) or not version:
                raise ValidationError("Package version is required.")

        elif self.resource_type == ResourceType.SERVICE:
            if self.desired.get("state") not in {"running", "stopped"}:
                raise ValidationError("Service state must be running or stopped.")

            if not isinstance(self.desired.get("enabled"), bool):
                raise ValidationError("Service enabled must be boolean.")

        elif self.resource_type == ResourceType.FILE:
            content = self.desired.get("content")
            mode = self.desired.get("mode", "0644")

            if not isinstance(content, str):
                raise ValidationError("File content must be text.")

            if not re.fullmatch(r"0[0-7]{3}", mode):
                raise ValidationError("Invalid file permission mode.")

            if os.path.isabs(self.name):
                raise ValidationError(
                    "Absolute file paths are disabled in the simulation."
                )

            if ".." in Path(self.name).parts:
                raise ValidationError("Path traversal is not permitted.")

        elif self.resource_type == ResourceType.SETTING:
            if "value" not in self.desired:
                raise ValidationError("Setting value is required.")


@dataclass
class ChangeRecord:
    resource_id: str
    status: ResourceStatus
    previous: Any
    current: Any
    timestamp: str
    reason: str


@dataclass
class ResourceResult:
    resource_id: str
    status: ResourceStatus
    message: str


@dataclass
class ConfigurationState:
    resources: dict[str, dict[str, Any]] = field(default_factory=dict)
    revision: int = 0

    def snapshot(self) -> dict[str, Any]:
        return copy.deepcopy({
            "resources": self.resources,
            "revision": self.revision,
        })


class ConfigurationManager:
    """
    In-memory configuration management engine.

    Reconciliation compares desired state with actual state.
    Only differences produce mutations.
    """

    def __init__(self, state: ConfigurationState | None = None):
        self.state = state or ConfigurationState()
        self.audit_log: list[ChangeRecord] = []
        self.execution_history: dict[str, str] = {}

    @staticmethod
    def canonical_hash(value: Any) -> str:
        serialized = json.dumps(
            value,
            sort_keys=True,
            separators=(",", ":"),
        )
        return hashlib.sha256(serialized.encode("utf-8")).hexdigest()

    @staticmethod
    def topological_sort(resources: list[Resource]) -> list[Resource]:
        resource_map = {r.resource_id: r for r in resources}

        if len(resource_map) != len(resources):
            raise ValidationError("Resource IDs must be unique.")

        for resource in resources:
            resource.validate()

            for dependency in resource.dependencies:
                if dependency not in resource_map:
                    raise DependencyError(
                        f"{resource.resource_id} requires missing resource "
                        f"{dependency}."
                    )

        visited: set[str] = set()
        active: set[str] = set()
        ordered: list[Resource] = []

        def visit(resource_id: str) -> None:
            if resource_id in active:
                raise DependencyError(
                    f"Dependency cycle detected at {resource_id}."
                )

            if resource_id in visited:
                return

            active.add(resource_id)

            for dependency in sorted(
                resource_map[resource_id].dependencies
            ):
                visit(dependency)

            active.remove(resource_id)
            visited.add(resource_id)
            ordered.append(resource_map[resource_id])

        for resource_id in sorted(resource_map):
            visit(resource_id)

        return ordered

    def inspect(self, resource: Resource) -> dict[str, Any] | None:
        return self.state.resources.get(resource.resource_id)

    def reconcile(self, resource: Resource) -> ResourceResult:
        resource.validate()

        current = self.inspect(resource)
        desired = {
            "type": resource.resource_type.value,
            "name": resource.name,
            "configuration": copy.deepcopy(resource.desired),
        }

        if current == desired:
            return ResourceResult(
                resource.resource_id,
                ResourceStatus.UNCHANGED,
                "Actual state already matches desired state.",
            )

        previous = copy.deepcopy(current)

        # A real infrastructure adapter would execute package-manager,
        # service-manager, filesystem, or API operations here.
        self.state.resources[resource.resource_id] = desired
        self.state.revision += 1

        self.audit_log.append(
            ChangeRecord(
                resource_id=resource.resource_id,
                status=ResourceStatus.APPLIED,
                previous=previous,
                current=copy.deepcopy(desired),
                timestamp=datetime.now(timezone.utc).isoformat(),
                reason="Desired and actual states differed.",
            )
        )

        return ResourceResult(
            resource.resource_id,
            ResourceStatus.APPLIED,
            "Configuration reconciled successfully.",
        )

    def apply(
        self,
        resources: list[Resource],
        operation_key: str,
    ) -> list[ResourceResult]:
        if not operation_key or len(operation_key) > 200:
            raise ValidationError("Invalid operation key.")

        ordered = self.topological_sort(resources)

        request_fingerprint = self.canonical_hash([
            {
                "id": r.resource_id,
                "type": r.resource_type.value,
                "name": r.name,
                "desired": r.desired,
                "dependencies": sorted(r.dependencies),
            }
            for r in ordered
        ])

        previous_fingerprint = self.execution_history.get(operation_key)

        if previous_fingerprint is not None:
            if previous_fingerprint != request_fingerprint:
                raise ValidationError(
                    "Idempotency key was reused with different input."
                )

            logger.info("Duplicate operation detected: %s", operation_key)

            return [
                ResourceResult(
                    r.resource_id,
                    ResourceStatus.UNCHANGED,
                    "Previously processed operation.",
                )
                for r in ordered
            ]

        snapshot = self.state.snapshot()
        audit_length = len(self.audit_log)

        try:
            applied_ids: set[str] = set()
            results: list[ResourceResult] = []

            for resource in ordered:
                if not set(resource.dependencies).issubset(applied_ids):
                    raise DependencyError(
                        f"Dependencies not satisfied for {resource.resource_id}."
                    )

                result = self.reconcile(resource)
                results.append(result)
                applied_ids.add(resource.resource_id)

            self.execution_history[operation_key] = request_fingerprint
            return results

        except Exception as exc:
            # Restore the in-memory state to the original snapshot.
            self.state.resources = snapshot["resources"]
            self.state.revision = snapshot["revision"]
            del self.audit_log[audit_length:]

            logger.exception("Configuration transaction failed.")

            raise ApplicationError(
                f"Application rolled back: {exc}"
            ) from exc

    def detect_drift(self, resources: list[Resource]) -> list[dict[str, Any]]:
        drift: list[dict[str, Any]] = []

        for resource in resources:
            expected = {
                "type": resource.resource_type.value,
                "name": resource.name,
                "configuration": resource.desired,
            }

            actual = self.inspect(resource)

            if actual != expected:
                drift.append({
                    "resource_id": resource.resource_id,
                    "expected_hash": self.canonical_hash(expected),
                    "actual_hash": (
                        self.canonical_hash(actual)
                        if actual is not None else None
                    ),
                    "drift_detected": True,
                })

        return drift

    def export_state(self, destination: Path) -> None:
        """
        Persist state atomically.

        Production deployments should use restrictive filesystem
        permissions, encrypted storage, and concurrency control.
        """
        destination.parent.mkdir(parents=True, exist_ok=True)

        payload = {
            "revision": self.state.revision,
            "resources": self.state.resources,
        }

        temporary_name: str | None = None

        try:
            with tempfile.NamedTemporaryFile(
                mode="w",
                encoding="utf-8",
                dir=destination.parent,
                delete=False,
            ) as temporary:
                temporary_name = temporary.name
                json.dump(payload, temporary, indent=2, sort_keys=True)
                temporary.flush()
                os.fsync(temporary.fileno())

            os.replace(temporary_name, destination)
            temporary_name = None

        finally:
            if temporary_name and os.path.exists(temporary_name):
                os.unlink(temporary_name)

    def load_state(self, source: Path) -> None:
        try:
            payload = json.loads(source.read_text(encoding="utf-8"))

            if not isinstance(payload, dict):
                raise ValidationError("Invalid state document.")

            revision = payload.get("revision")
            resources = payload.get("resources")

            if (
                not isinstance(revision, int)
                or revision < 0
                or not isinstance(resources, dict)
            ):
                raise ValidationError("Invalid state structure.")

            self.state = ConfigurationState(
                resources=resources,
                revision=revision,
            )

        except (OSError, json.JSONDecodeError) as exc:
            raise ConfigurationError(
                f"Cannot load state: {exc}"
            ) from exc

    def rollback_last_change(self) -> bool:
        if not self.audit_log:
            return False

        change = self.audit_log[-1]

        if change.previous is None:
            self.state.resources.pop(change.resource_id, None)
        else:
            self.state.resources[change.resource_id] = copy.deepcopy(
                change.previous
            )

        self.state.revision += 1

        self.audit_log.append(
            ChangeRecord(
                resource_id=change.resource_id,
                status=ResourceStatus.ROLLED_BACK,
                previous=change.current,
                current=change.previous,
                timestamp=datetime.now(timezone.utc).isoformat(),
                reason="Manual rollback.",
            )
        )

        return True


def build_example() -> list[Resource]:
    return [
        Resource(
            resource_id="package_nginx",
            resource_type=ResourceType.PACKAGE,
            name="nginx",
            desired={"version": "1.26.2"},
        ),
        Resource(
            resource_id="web_configuration",
            resource_type=ResourceType.FILE,
            name="nginx.conf",
            desired={
                "content": "worker_processes auto;\n",
                "mode": "0644",
            },
            dependencies=("package_nginx",),
        ),
        Resource(
            resource_id="nginx_service",
            resource_type=ResourceType.SERVICE,
            name="nginx",
            desired={
                "state": "running",
                "enabled": True,
            },
            dependencies=("package_nginx", "web_configuration"),
        ),
        Resource(
            resource_id="application_port",
            resource_type=ResourceType.SETTING,
            name="application.port",
            desired={"value": 8080},
        ),
    ]


def run_tests() -> None:
    manager = ConfigurationManager()
    resources = build_example()

    first = manager.apply(resources, "deployment-001")
    assert len(first) == 4
    assert manager.state.revision == 4

    second = manager.apply(resources, "deployment-002")
    assert all(
        result.status == ResourceStatus.UNCHANGED
        for result in second
    )
    assert manager.state.revision == 4

    drift = manager.detect_drift(resources)
    assert not drift

    # Simulate manual configuration drift.
    manager.state.resources["nginx_service"]["configuration"]["state"] = (
        "stopped"
    )

    drift = manager.detect_drift(resources)
    assert len(drift) == 1

    manager.apply(resources, "deployment-003")
    assert not manager.detect_drift(resources)

    try:
        manager.apply(
            resources,
            "deployment-003",
        )
    except ValidationError:
        pass
    else:
        raise AssertionError("Idempotency key conflict was not detected.")

    cycle = [
        Resource(
            "a",
            ResourceType.SETTING,
            "a",
            {"value": 1},
            ("b",),
        ),
        Resource(
            "b",
            ResourceType.SETTING,
            "b",
            {"value": 2},
            ("a",),
        ),
    ]

    try:
        manager.topological_sort(cycle)
    except DependencyError:
        pass
    else:
        raise AssertionError("Dependency cycle was not detected.")

    assert manager.rollback_last_change()

    print("All configuration management tests passed.")


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Infrastructure configuration management simulator."
    )
    parser.add_argument(
        "--state",
        type=Path,
        default=Path("configuration-state.json"),
    )
    parser.add_argument(
        "--test",
        action="store_true",
    )
    parser.add_argument(
        "--export",
        action="store_true",
    )
    args = parser.parse_args()

    if args.test:
        run_tests()
        return 0

    manager = ConfigurationManager()

    if args.state.exists():
        manager.load_state(args.state)

    resources = build_example()

    try:
        results = manager.apply(resources, "example-deployment-001")

        for result in results:
            print(
                f"{result.resource_id}: "
                f"{result.status.value} - {result.message}"
            )

        print("\nConfiguration drift:")
        print(json.dumps(manager.detect_drift(resources), indent=2))

        if args.export:
            manager.export_state(args.state)
            print(f"\nState exported to {args.state}")

        print(f"State revision: {manager.state.revision}")

    except ConfigurationError as exc:
        logger.error("%s", exc)
        return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
