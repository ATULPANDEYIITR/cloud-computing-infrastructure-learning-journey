#!/usr/bin/env python3
"""Terraform Modules: reusable infrastructure abstraction and validation.

A self-contained Terraform module registry and execution-plan simulator.
Uses only the Python standard library.
"""

from __future__ import annotations

import json
import re
import sys
from dataclasses import dataclass, field, asdict
from enum import Enum
from pathlib import Path
from typing import Any


class ModuleError(Exception):
    """Base exception for module-related failures."""


class ValidationError(ModuleError):
    """Raised when module configuration is invalid."""


class DependencyError(ModuleError):
    """Raised when module dependencies are invalid."""


class DeploymentError(ModuleError):
    """Raised when deployment state cannot be updated."""


class ValueType(str, Enum):
    STRING = "string"
    NUMBER = "number"
    BOOLEAN = "bool"
    LIST = "list"
    MAP = "map"


class DeploymentStatus(str, Enum):
    PENDING = "pending"
    VALIDATED = "validated"
    PLANNED = "planned"
    APPLIED = "applied"
    FAILED = "failed"


@dataclass(frozen=True)
class InputVariable:
    name: str
    value_type: ValueType
    description: str
    required: bool = True
    default: Any = None
    sensitive: bool = False
    allowed_values: tuple[Any, ...] = ()
    minimum: float | None = None
    maximum: float | None = None

    def validate(self, value: Any) -> None:
        if value is None:
            if self.required and self.default is None:
                raise ValidationError(
                    f"Required input '{self.name}' is missing."
                )
            return

        checks = {
            ValueType.STRING: lambda x: isinstance(x, str),
            ValueType.NUMBER: lambda x: (
                isinstance(x, (int, float))
                and not isinstance(x, bool)
            ),
            ValueType.BOOLEAN: lambda x: isinstance(x, bool),
            ValueType.LIST: lambda x: isinstance(x, list),
            ValueType.MAP: lambda x: isinstance(x, dict),
        }

        if not checks[self.value_type](value):
            raise ValidationError(
                f"Input '{self.name}' must have type "
                f"{self.value_type.value}."
            )

        if self.allowed_values and value not in self.allowed_values:
            raise ValidationError(
                f"Input '{self.name}' must be one of "
                f"{self.allowed_values}."
            )

        if self.value_type == ValueType.NUMBER:
            if self.minimum is not None and value < self.minimum:
                raise ValidationError(
                    f"Input '{self.name}' is below its minimum."
                )
            if self.maximum is not None and value > self.maximum:
                raise ValidationError(
                    f"Input '{self.name}' exceeds its maximum."
                )


@dataclass(frozen=True)
class OutputDefinition:
    name: str
    description: str
    sensitive: bool = False


@dataclass
class TerraformModule:
    name: str
    version: str
    description: str
    source: str
    inputs: dict[str, InputVariable]
    outputs: dict[str, OutputDefinition]
    dependencies: list[str] = field(default_factory=list)
    resources: list[str] = field(default_factory=list)

    def validate_metadata(self) -> None:
        if not re.fullmatch(r"[a-z][a-z0-9_-]*", self.name):
            raise ValidationError(f"Invalid module name: {self.name}")

        if not re.fullmatch(r"\d+\.\d+\.\d+", self.version):
            raise ValidationError(
                f"Invalid semantic version: {self.version}"
            )

        if not self.source.strip():
            raise ValidationError("Module source cannot be empty.")

        for key, variable in self.inputs.items():
            if key != variable.name:
                raise ValidationError("Input dictionary key mismatch.")

        for key, output in self.outputs.items():
            if key != output.name:
                raise ValidationError("Output dictionary key mismatch.")


@dataclass
class Deployment:
    deployment_id: str
    module_name: str
    inputs: dict[str, Any]
    status: DeploymentStatus = DeploymentStatus.PENDING
    outputs: dict[str, Any] = field(default_factory=dict)
    errors: list[str] = field(default_factory=list)


class ModuleRegistry:
    def __init__(self):
        self._modules: dict[str, TerraformModule] = {}

    def register(self, module: TerraformModule) -> None:
        module.validate_metadata()

        if module.name in self._modules:
            existing = self._modules[module.name]
            if existing.version == module.version:
                raise ValidationError(
                    f"Module version already registered: "
                    f"{module.name}@{module.version}"
                )

        self._modules[module.name] = module

    def get(self, name: str) -> TerraformModule:
        try:
            return self._modules[name]
        except KeyError as exc:
            raise ModuleError(
                f"Unknown module: {name}"
            ) from exc

    def list_modules(self) -> list[str]:
        return sorted(self._modules)


class ModuleValidator:
    @staticmethod
    def validate_inputs(
        module: TerraformModule,
        supplied: dict[str, Any],
    ) -> dict[str, Any]:
        if not isinstance(supplied, dict):
            raise ValidationError("Inputs must be a dictionary.")

        unknown = set(supplied) - set(module.inputs)
        if unknown:
            raise ValidationError(
                f"Unknown inputs: {sorted(unknown)}"
            )

        resolved = {}

        for name, definition in module.inputs.items():
            value = supplied.get(name, definition.default)
            definition.validate(value)

            if value is not None:
                resolved[name] = value

        return resolved


class DependencyResolver:
    """Topologically orders modules and detects dependency cycles."""

    def __init__(self, registry: ModuleRegistry):
        self.registry = registry

    def resolve(self, root_modules: list[str]) -> list[str]:
        visited: set[str] = set()
        active: set[str] = set()
        result: list[str] = []

        def visit(name: str) -> None:
            if name in active:
                raise DependencyError(
                    f"Circular dependency detected at '{name}'."
                )

            if name in visited:
                return

            module = self.registry.get(name)
            active.add(name)

            for dependency in sorted(module.dependencies):
                visit(dependency)

            active.remove(name)
            visited.add(name)
            result.append(name)

        for name in sorted(set(root_modules)):
            visit(name)

        return result


class InfrastructurePlanner:
    def __init__(self, registry: ModuleRegistry):
        self.registry = registry
        self.validator = ModuleValidator()
        self.resolver = DependencyResolver(registry)

    def plan(
        self,
        deployment_id: str,
        module_name: str,
        inputs: dict[str, Any],
    ) -> dict[str, Any]:
        if not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", deployment_id):
            raise ValidationError("Invalid deployment identifier.")

        module = self.registry.get(module_name)
        resolved_inputs = self.validator.validate_inputs(
            module, inputs
        )

        order = self.resolver.resolve([module_name])

        return {
            "deployment_id": deployment_id,
            "root_module": module_name,
            "module_version": module.version,
            "execution_order": order,
            "resources": module.resources,
            "inputs": self._redact_inputs(module, resolved_inputs),
            "status": DeploymentStatus.PLANNED.value,
        }

    @staticmethod
    def _redact_inputs(
        module: TerraformModule,
        inputs: dict[str, Any],
    ) -> dict[str, Any]:
        result = {}

        for name, value in inputs.items():
            definition = module.inputs[name]
            result[name] = (
                "[REDACTED]" if definition.sensitive else value
            )

        return result


class DeploymentManager:
    """Demonstrates deployment lifecycle without provisioning cloud resources."""

    def __init__(self, planner: InfrastructurePlanner):
        self.planner = planner
        self.deployments: dict[str, Deployment] = {}

    def create(
        self,
        deployment_id: str,
        module_name: str,
        inputs: dict[str, Any],
    ) -> Deployment:
        if deployment_id in self.deployments:
            raise DeploymentError(
                f"Deployment already exists: {deployment_id}"
            )

        deployment = Deployment(
            deployment_id=deployment_id,
            module_name=module_name,
            inputs=inputs.copy(),
        )

        self.deployments[deployment_id] = deployment

        try:
            self.planner.plan(
                deployment_id,
                module_name,
                inputs,
            )
            deployment.status = DeploymentStatus.PLANNED
        except ModuleError as exc:
            deployment.status = DeploymentStatus.FAILED
            deployment.errors.append(str(exc))
            raise

        return deployment

    def apply_simulation(self, deployment_id: str) -> Deployment:
        if deployment_id not in self.deployments:
            raise DeploymentError("Deployment does not exist.")

        deployment = self.deployments[deployment_id]

        if deployment.status != DeploymentStatus.PLANNED:
            raise DeploymentError(
                "Only planned deployments can be applied."
            )

        module = self.planner.registry.get(deployment.module_name)

        # Simulated outputs are metadata, not real cloud resource IDs.
        deployment.outputs = {
            name: f"simulated:{deployment.deployment_id}:{name}"
            for name in module.outputs
            if not module.outputs[name].sensitive
        }

        deployment.status = DeploymentStatus.APPLIED
        return deployment

    def report(self) -> list[dict[str, Any]]:
        return [
            {
                "id": deployment.deployment_id,
                "module": deployment.module_name,
                "status": deployment.status.value,
                "errors": deployment.errors,
            }
            for deployment in self.deployments.values()
        ]


def build_example_registry() -> ModuleRegistry:
    registry = ModuleRegistry()

    network = TerraformModule(
        name="network",
        version="1.0.0",
        description="Reusable virtual network module.",
        source="./modules/network",
        inputs={
            "cidr_block": InputVariable(
                "cidr_block",
                ValueType.STRING,
                "Network address range.",
            ),
            "environment": InputVariable(
                "environment",
                ValueType.STRING,
                "Deployment environment.",
                allowed_values=("development", "staging", "production"),
            ),
        },
        outputs={
            "network_id": OutputDefinition(
                "network_id", "Network identifier."
            ),
        },
        resources=[
            "aws_vpc.main",
            "aws_subnet.public",
        ],
    )

    database = TerraformModule(
        name="database",
        version="1.0.0",
        description="Reusable database module.",
        source="./modules/database",
        inputs={
            "instance_class": InputVariable(
                "instance_class",
                ValueType.STRING,
                "Database instance class.",
                default="db.t3.micro",
                required=False,
            ),
            "storage_gb": InputVariable(
                "storage_gb",
                ValueType.NUMBER,
                "Allocated database storage.",
                default=20,
                required=False,
                minimum=20,
                maximum=1000,
            ),
            "admin_password": InputVariable(
                "admin_password",
                ValueType.STRING,
                "Database administrator password.",
                sensitive=True,
            ),
        },
        outputs={
            "database_endpoint": OutputDefinition(
                "database_endpoint",
                "Database connection endpoint.",
            ),
            "database_password": OutputDefinition(
                "database_password",
                "Sensitive administrator credential.",
                sensitive=True,
            ),
        },
        dependencies=["network"],
        resources=[
            "aws_db_subnet_group.main",
            "aws_db_instance.main",
        ],
    )

    registry.register(network)
    registry.register(database)

    return registry


def run_tests() -> None:
    registry = build_example_registry()
    resolver = DependencyResolver(registry)

    assert resolver.resolve(["database"]) == [
        "network",
        "database",
    ]

    database = registry.get("database")

    resolved = ModuleValidator.validate_inputs(
        database,
        {
            "admin_password": "Example-Secret-123!",
            "storage_gb": 100,
        },
    )

    assert resolved["storage_gb"] == 100

    try:
        ModuleValidator.validate_inputs(
            database,
            {
                "admin_password": "secret",
                "storage_gb": 10,
            },
        )
        raise AssertionError("Invalid storage was accepted.")
    except ValidationError:
        pass

    try:
        ModuleValidator.validate_inputs(
            database,
            {
                "admin_password": "secret",
                "unexpected": True,
            },
        )
        raise AssertionError("Unknown input was accepted.")
    except ValidationError:
        pass

    print("All validation tests passed.")


def main() -> int:
    registry = build_example_registry()
    planner = InfrastructurePlanner(registry)
    manager = DeploymentManager(planner)

    try:
        run_tests()

        plan = planner.plan(
            "deployment-001",
            "database",
            {
                "admin_password": "Example-Secret-123!",
                "storage_gb": 100,
                "instance_class": "db.t3.micro",
            },
        )

        print("\nInfrastructure plan:")
        print(json.dumps(plan, indent=2))

        deployment = manager.create(
            "deployment-002",
            "database",
            {
                "admin_password": "Example-Secret-123!",
                "storage_gb": 100,
            },
        )

        manager.apply_simulation(deployment.deployment_id)

        print("\nDeployment report:")
        print(json.dumps(manager.report(), indent=2))

        return 0

    except ModuleError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
