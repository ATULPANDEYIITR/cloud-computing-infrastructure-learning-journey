#!/usr/bin/env python3
"""
Infrastructure as Code Fundamentals
Declarative infrastructure, imperative execution, reproducibility,
version control, state management, drift detection, and safe execution.

Runs with Python 3.10+ using only the standard library.
"""

from __future__ import annotations

import copy
import hashlib
import json
import logging
import re
import sys
import unittest

from dataclasses import dataclass, field, asdict
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path
from typing import Any


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)

LOGGER = logging.getLogger("iac")


# ============================================================
# 1. DOMAIN TYPES
# ============================================================

class ResourceType(Enum):
    NETWORK = "network"
    SERVER = "server"
    DATABASE = "database"
    STORAGE = "storage"


class Action(Enum):
    CREATE = "create"
    UPDATE = "update"
    DELETE = "delete"
    NO_CHANGE = "no_change"


class RunStatus(Enum):
    PLANNED = "planned"
    APPLIED = "applied"
    FAILED = "failed"


class InfrastructureError(Exception):
    """Base infrastructure management exception."""


class ValidationError(InfrastructureError):
    pass


class ApplyError(InfrastructureError):
    pass


@dataclass
class Resource:
    resource_id: str
    resource_type: ResourceType
    properties: dict[str, Any]

    def validate(self) -> None:
        if not re.fullmatch(r"[a-z][a-z0-9_-]{2,39}", self.resource_id):
            raise ValidationError(
                f"Invalid resource identifier: {self.resource_id}"
            )

        if not isinstance(self.properties, dict):
            raise ValidationError("Properties must be a dictionary.")

        if self.resource_type == ResourceType.SERVER:
            cpu = self.properties.get("cpu")
            memory = self.properties.get("memory_gb")

            if not isinstance(cpu, int) or not 1 <= cpu <= 128:
                raise ValidationError("Server CPU must be between 1 and 128.")

            if not isinstance(memory, int) or not 1 <= memory <= 2048:
                raise ValidationError("Invalid server memory.")

            if not self.properties.get("network_id"):
                raise ValidationError("Server requires a network_id.")

        elif self.resource_type == ResourceType.DATABASE:
            if not self.properties.get("engine"):
                raise ValidationError("Database engine is required.")

            if self.properties.get("public_access", False):
                raise ValidationError(
                    "Public database access is prohibited."
                )

        elif self.resource_type == ResourceType.STORAGE:
            if self.properties.get("public_access", False):
                raise ValidationError(
                    "Public storage access is prohibited."
                )


@dataclass
class InfrastructureConfig:
    environment: str
    version: str
    resources: list[Resource]

    def validate(self) -> None:
        if self.environment not in {"development", "staging", "production"}:
            raise ValidationError("Unsupported environment.")

        if not re.fullmatch(r"\d+\.\d+\.\d+", self.version):
            raise ValidationError("Configuration version must be semantic.")

        identifiers = set()

        for resource in self.resources:
            resource.validate()

            if resource.resource_id in identifiers:
                raise ValidationError(
                    f"Duplicate resource: {resource.resource_id}"
                )

            identifiers.add(resource.resource_id)

        # Validate references between resources.
        for resource in self.resources:
            if resource.resource_type == ResourceType.SERVER:
                network_id = resource.properties["network_id"]

                network = next(
                    (
                        item for item in self.resources
                        if item.resource_id == network_id
                    ),
                    None
                )

                if network is None or network.resource_type != ResourceType.NETWORK:
                    raise ValidationError(
                        f"Missing network dependency: {network_id}"
                    )


@dataclass
class Change:
    resource_id: str
    action: Action
    before: dict[str, Any] | None
    after: dict[str, Any] | None


@dataclass
class ExecutionRecord:
    run_id: str
    config_hash: str
    timestamp: str
    status: RunStatus
    changes: list[Change] = field(default_factory=list)


# ============================================================
# 2. DECLARATIVE CONFIGURATION
# ============================================================

def example_configuration() -> InfrastructureConfig:
    return InfrastructureConfig(
        environment="development",
        version="1.0.0",
        resources=[
            Resource(
                "main-network",
                ResourceType.NETWORK,
                {
                    "cidr": "10.0.0.0/16",
                    "region": "ap-south-1"
                }
            ),
            Resource(
                "application-server",
                ResourceType.SERVER,
                {
                    "cpu": 4,
                    "memory_gb": 16,
                    "network_id": "main-network",
                    "region": "ap-south-1"
                }
            ),
            Resource(
                "application-database",
                ResourceType.DATABASE,
                {
                    "engine": "postgresql",
                    "version": "18",
                    "storage_gb": 100,
                    "public_access": False
                }
            ),
            Resource(
                "application-storage",
                ResourceType.STORAGE,
                {
                    "capacity_gb": 500,
                    "encryption": True,
                    "public_access": False
                }
            )
        ]
    )


def resource_snapshot(resource: Resource) -> dict[str, Any]:
    return {
        "type": resource.resource_type.value,
        "properties": copy.deepcopy(resource.properties)
    }


def canonical_hash(config: InfrastructureConfig) -> str:
    """Generate a stable hash independent of resource list ordering."""

    document = {
        "environment": config.environment,
        "version": config.version,
        "resources": sorted(
            [
                {
                    "id": resource.resource_id,
                    **resource_snapshot(resource)
                }
                for resource in config.resources
            ],
            key=lambda item: item["id"]
        )
    }

    serialized = json.dumps(
        document,
        sort_keys=True,
        separators=(",", ":")
    )

    return hashlib.sha256(serialized.encode("utf-8")).hexdigest()


# ============================================================
# 3. SIMULATED INFRASTRUCTURE PROVIDER
# ============================================================

class InfrastructureProvider:
    """
    Simulates infrastructure operations.

    This implementation does not create real cloud resources.
    """

    def __init__(self):
        self.resources: dict[str, dict[str, Any]] = {}

    def inspect(self) -> dict[str, dict[str, Any]]:
        return copy.deepcopy(self.resources)

    def create(self, resource_id: str, desired: dict[str, Any]) -> None:
        if resource_id in self.resources:
            raise ApplyError(f"Resource already exists: {resource_id}")

        self.resources[resource_id] = copy.deepcopy(desired)

    def update(self, resource_id: str, desired: dict[str, Any]) -> None:
        if resource_id not in self.resources:
            raise ApplyError(f"Resource does not exist: {resource_id}")

        self.resources[resource_id] = copy.deepcopy(desired)

    def delete(self, resource_id: str) -> None:
        if resource_id not in self.resources:
            raise ApplyError(f"Resource does not exist: {resource_id}")

        del self.resources[resource_id]

    def seed_drift(self, resource_id: str, properties: dict[str, Any]) -> None:
        """Simulate an external manual modification."""

        if resource_id not in self.resources:
            raise ApplyError("Cannot modify a missing resource.")

        self.resources[resource_id]["properties"].update(properties)


# ============================================================
# 4. DECLARATIVE PLANNING ENGINE
# ============================================================

class PlanningEngine:

    @staticmethod
    def plan(
        config: InfrastructureConfig,
        actual: dict[str, dict[str, Any]]
    ) -> list[Change]:

        config.validate()

        desired = {
            resource.resource_id: resource_snapshot(resource)
            for resource in config.resources
        }

        changes = []

        # Creation and update decisions.
        for resource_id, desired_state in sorted(desired.items()):
            current_state = actual.get(resource_id)

            if current_state is None:
                action = Action.CREATE
            elif current_state != desired_state:
                action = Action.UPDATE
            else:
                action = Action.NO_CHANGE

            changes.append(
                Change(
                    resource_id,
                    action,
                    copy.deepcopy(current_state),
                    copy.deepcopy(desired_state)
                )
            )

        # Resources not present in configuration are candidates for deletion.
        for resource_id, current_state in sorted(actual.items()):
            if resource_id not in desired:
                changes.append(
                    Change(
                        resource_id,
                        Action.DELETE,
                        copy.deepcopy(current_state),
                        None
                    )
                )

        return changes


# ============================================================
# 5. IMPERATIVE EXECUTION ENGINE
# ============================================================

class ApplyEngine:

    def __init__(self, provider: InfrastructureProvider):
        self.provider = provider

    def apply(
        self,
        changes: list[Change],
        approved: bool = False
    ) -> None:

        if not approved:
            raise ApplyError(
                "Execution requires explicit approval."
            )

        original_state = self.provider.inspect()

        try:
            # Create and update resources before deleting obsolete resources.
            ordered = sorted(
                changes,
                key=lambda change: (
                    2 if change.action == Action.DELETE else
                    0 if change.action == Action.CREATE else 1,
                    change.resource_id
                )
            )

            for change in ordered:
                if change.action == Action.CREATE:
                    self.provider.create(
                        change.resource_id,
                        change.after
                    )

                elif change.action == Action.UPDATE:
                    self.provider.update(
                        change.resource_id,
                        change.after
                    )

                elif change.action == Action.DELETE:
                    self.provider.delete(change.resource_id)

        except Exception as exc:
            # Simulated transactional rollback.
            self.provider.resources = original_state

            raise ApplyError(
                f"Execution failed; original state restored: {exc}"
            ) from exc


# ============================================================
# 6. VERSION CONTROL AND STATE MANAGEMENT
# ============================================================

class ConfigurationRepository:

    def __init__(self, root: Path):
        self.root = root
        self.root.mkdir(parents=True, exist_ok=True)

    def save_version(
        self,
        config: InfrastructureConfig
    ) -> Path:

        config.validate()

        data = {
            "environment": config.environment,
            "version": config.version,
            "resources": [
                {
                    "resource_id": item.resource_id,
                    "resource_type": item.resource_type.value,
                    "properties": item.properties
                }
                for item in config.resources
            ]
        }

        filename = f"{config.environment}-{config.version}.json"
        path = self.root / filename

        if path.exists():
            raise InfrastructureError(
                "Immutable configuration version already exists."
            )

        path.write_text(
            json.dumps(data, indent=2, sort_keys=True),
            encoding="utf-8"
        )

        return path

    @staticmethod
    def load(path: Path) -> InfrastructureConfig:

        data = json.loads(path.read_text(encoding="utf-8"))

        config = InfrastructureConfig(
            environment=data["environment"],
            version=data["version"],
            resources=[
                Resource(
                    item["resource_id"],
                    ResourceType(item["resource_type"]),
                    item["properties"]
                )
                for item in data["resources"]
            ]
        )

        config.validate()
        return config


class StateManager:

    def __init__(self, path: Path):
        self.path = path

    def save(self, state: dict[str, Any]) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)

        temporary = self.path.with_suffix(".tmp")

        temporary.write_text(
            json.dumps(state, indent=2, sort_keys=True),
            encoding="utf-8"
        )

        temporary.replace(self.path)

    def load(self) -> dict[str, Any]:
        if not self.path.exists():
            return {}

        return json.loads(self.path.read_text(encoding="utf-8"))


# ============================================================
# 7. EXECUTION AUDIT
# ============================================================

def display_plan(changes: list[Change]) -> None:
    print("\nINFRASTRUCTURE PLAN")
    print("-" * 65)

    for change in changes:
        print(
            f"{change.action.value.upper():12} "
            f"{change.resource_id}"
        )

    counts = {
        action.value: sum(
            change.action == action for change in changes
        )
        for action in Action
    }

    print("-" * 65)
    print("Plan statistics:", counts)


# ============================================================
# 8. TESTING
# ============================================================

class InfrastructureTests(unittest.TestCase):

    def test_configuration_validation(self):
        config = example_configuration()
        config.validate()

    def test_duplicate_resources(self):
        config = example_configuration()
        config.resources.append(config.resources[0])

        with self.assertRaises(ValidationError):
            config.validate()

    def test_public_database_rejected(self):
        resource = Resource(
            "unsafe-database",
            ResourceType.DATABASE,
            {
                "engine": "postgresql",
                "public_access": True
            }
        )

        with self.assertRaises(ValidationError):
            resource.validate()

    def test_plan_and_apply(self):
        config = example_configuration()
        provider = InfrastructureProvider()

        changes = PlanningEngine.plan(config, provider.inspect())

        self.assertEqual(
            sum(item.action == Action.CREATE for item in changes),
            4
        )

        ApplyEngine(provider).apply(changes, approved=True)

        self.assertEqual(len(provider.inspect()), 4)

        second_plan = PlanningEngine.plan(
            config,
            provider.inspect()
        )

        self.assertTrue(
            all(item.action == Action.NO_CHANGE for item in second_plan)
        )

    def test_drift_detection(self):
        config = example_configuration()
        provider = InfrastructureProvider()

        changes = PlanningEngine.plan(config, provider.inspect())
        ApplyEngine(provider).apply(changes, approved=True)

        provider.seed_drift(
            "application-server",
            {"cpu": 8}
        )

        drift_plan = PlanningEngine.plan(
            config,
            provider.inspect()
        )

        server_change = next(
            item for item in drift_plan
            if item.resource_id == "application-server"
        )

        self.assertEqual(server_change.action, Action.UPDATE)

    def test_unapproved_execution(self):
        provider = InfrastructureProvider()

        with self.assertRaises(ApplyError):
            ApplyEngine(provider).apply([], approved=False)


# ============================================================
# 9. APPLICATION ENTRY POINT
# ============================================================

def main() -> None:

    print("INFRASTRUCTURE AS CODE SIMULATOR")
    print("=" * 65)

    config = example_configuration()
    config.validate()

    provider = InfrastructureProvider()

    repository = ConfigurationRepository(
        Path("iac-configurations")
    )

    state_manager = StateManager(
        Path("iac-state/development.json")
    )

    try:
        saved_path = repository.save_version(config)
        print(f"Configuration saved: {saved_path}")

    except InfrastructureError as exc:
        print(f"Version storage: {exc}")

    config_digest = canonical_hash(config)

    print("Configuration SHA-256:", config_digest)

    plan = PlanningEngine.plan(
        config,
        provider.inspect()
    )

    display_plan(plan)

    executor = ApplyEngine(provider)

    executor.apply(plan, approved=True)

    print("\nAPPLY COMPLETED")
    print("Provisioned resources:", len(provider.inspect()))

    state_manager.save(provider.inspect())

    print("\nSTATE FILE UPDATED")

    # External modification creates infrastructure drift.
    provider.seed_drift(
        "application-server",
        {"cpu": 8}
    )

    print("\nDRIFT DETECTION")

    drift_plan = PlanningEngine.plan(
        config,
        provider.inspect()
    )

    display_plan(drift_plan)

    executor.apply(drift_plan, approved=True)

    print("\nDRIFT CORRECTED")

    final_plan = PlanningEngine.plan(
        config,
        provider.inspect()
    )

    assert all(
        item.action == Action.NO_CHANGE
        for item in final_plan
    )

    print("Final infrastructure matches desired configuration.")

    print("\nUNIT TESTS")
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(
        InfrastructureTests
    )

    result = unittest.TextTestRunner(verbosity=2).run(suite)

    if not result.wasSuccessful():
        sys.exit(1)


if __name__ == "__main__":
    main()
