#!/usr/bin/env python3
"""
Advanced Terraform Workflow Simulator

Demonstrates:
- Resource dependencies and dependency graphs
- Terraform workspaces and state isolation
- Lifecycle rules
- Provisioners and failure handling
- Dynamic block configuration
- Resource planning, validation, and execution
- Dependency-aware destruction
- State persistence and audit logging

Python 3.10+
Uses only the Python standard library.
"""

from __future__ import annotations

import json
import logging
import re
import sys
import tempfile
from collections import defaultdict, deque
from dataclasses import asdict, dataclass, field
from enum import Enum
from pathlib import Path
from typing import Any


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s %(asctime)s %(message)s",
)
logger = logging.getLogger("terraform-simulator")


class TerraformError(Exception):
    """Base exception for Terraform simulation errors."""


class ValidationError(TerraformError):
    pass


class DependencyError(TerraformError):
    pass


class ProvisionerError(TerraformError):
    pass


class ResourceState(str, Enum):
    PLANNED = "planned"
    CREATED = "created"
    UPDATED = "updated"
    REPLACED = "replaced"
    DESTROYED = "destroyed"
    FAILED = "failed"


class Action(str, Enum):
    CREATE = "create"
    UPDATE = "update"
    REPLACE = "replace"
    NO_OP = "no-op"
    DESTROY = "destroy"


@dataclass
class Lifecycle:
    create_before_destroy: bool = False
    prevent_destroy: bool = False
    ignore_changes: set[str] = field(default_factory=set)
    replace_triggered_by: set[str] = field(default_factory=set)


@dataclass
class Provisioner:
    name: str
    command: str
    when: str = "create"
    fail: bool = False


@dataclass
class DynamicBlock:
    block_name: str
    entries: list[dict[str, Any]]
    required_fields: set[str] = field(default_factory=set)

    def expand(self) -> list[dict[str, Any]]:
        expanded = []

        for index, entry in enumerate(self.entries):
            if not isinstance(entry, dict):
                raise ValidationError(
                    f"Dynamic block {self.block_name}: "
                    f"entry {index} must be an object"
                )

            missing = self.required_fields - entry.keys()
            if missing:
                raise ValidationError(
                    f"Dynamic block {self.block_name}: "
                    f"missing fields {sorted(missing)}"
                )

            expanded.append(dict(entry))

        return expanded


@dataclass
class Resource:
    name: str
    resource_type: str
    attributes: dict[str, Any]
    dependencies: set[str] = field(default_factory=set)
    lifecycle: Lifecycle = field(default_factory=Lifecycle)
    provisioners: list[Provisioner] = field(default_factory=list)
    dynamic_blocks: list[DynamicBlock] = field(default_factory=list)
    state: ResourceState = ResourceState.PLANNED

    def validate(self) -> None:
        if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_-]*", self.name):
            raise ValidationError(f"Invalid resource name: {self.name}")

        if not self.resource_type.strip():
            raise ValidationError("Resource type cannot be empty")

        if not isinstance(self.attributes, dict):
            raise ValidationError("Resource attributes must be an object")

        for block in self.dynamic_blocks:
            block.expand()


@dataclass
class Workspace:
    name: str
    resources: dict[str, Resource] = field(default_factory=dict)
    state_version: int = 0
    outputs: dict[str, Any] = field(default_factory=dict)


@dataclass(frozen=True)
class PlanItem:
    resource_name: str
    action: Action
    reason: str


class DependencyGraph:
    """Topological sorting and cycle detection."""

    @staticmethod
    def order(resources: dict[str, Resource]) -> list[str]:
        indegree = {name: 0 for name in resources}
        dependents: dict[str, list[str]] = defaultdict(list)

        for name, resource in resources.items():
            for dependency in resource.dependencies:
                if dependency not in resources:
                    raise DependencyError(
                        f"{name} depends on missing resource {dependency}"
                    )

                indegree[name] += 1
                dependents[dependency].append(name)

        queue = deque(sorted(
            name for name, degree in indegree.items() if degree == 0
        ))

        result = []

        while queue:
            current = queue.popleft()
            result.append(current)

            for dependent in sorted(dependents[current]):
                indegree[dependent] -= 1

                if indegree[dependent] == 0:
                    queue.append(dependent)

        if len(result) != len(resources):
            cyclic = sorted(
                name for name, degree in indegree.items() if degree > 0
            )
            raise DependencyError(
                f"Dependency cycle detected involving {cyclic}"
            )

        return result


class TerraformSimulator:
    """Simulates workspace-specific Terraform operations."""

    def __init__(self, state_directory: Path):
        self.state_directory = state_directory.resolve()
        self.state_directory.mkdir(parents=True, exist_ok=True)
        self.workspaces: dict[str, Workspace] = {}
        self.current_workspace: str | None = None
        self.audit_log: list[dict[str, Any]] = []

    def create_workspace(self, name: str) -> None:
        if not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", name):
            raise ValidationError("Invalid workspace name")

        if name in self.workspaces:
            raise ValidationError(f"Workspace already exists: {name}")

        self.workspaces[name] = Workspace(name=name)
        self._record("workspace_created", name)
        logger.info("Created workspace %s", name)

    def select_workspace(self, name: str) -> None:
        if name not in self.workspaces:
            raise ValidationError(f"Unknown workspace: {name}")

        self.current_workspace = name
        logger.info("Selected workspace %s", name)

    def _workspace(self) -> Workspace:
        if self.current_workspace is None:
            raise TerraformError("No workspace selected")

        return self.workspaces[self.current_workspace]

    def add_resource(self, resource: Resource) -> None:
        workspace = self._workspace()
        resource.validate()

        if resource.name in workspace.resources:
            raise ValidationError(
                f"Duplicate resource: {resource.name}"
            )

        workspace.resources[resource.name] = resource

        try:
            DependencyGraph.order(workspace.resources)
        except Exception:
            del workspace.resources[resource.name]
            raise

        self._record("resource_registered", resource.name)

    def plan(self) -> list[PlanItem]:
        workspace = self._workspace()
        order = DependencyGraph.order(workspace.resources)
        result = []

        for name in order:
            resource = workspace.resources[name]
            existing = resource.state

            if existing == ResourceState.CREATED:
                action = Action.NO_OP
                reason = "Resource already exists in workspace state"
            elif existing in (
                ResourceState.UPDATED,
                ResourceState.REPLACED,
            ):
                action = Action.NO_OP
                reason = "Resource matches the simulated configuration"
            else:
                action = Action.CREATE
                reason = "Resource is absent or not successfully created"

            result.append(PlanItem(name, action, reason))

        return result

    def _run_provisioners(
        self,
        resource: Resource,
        when: str,
    ) -> None:
        for provisioner in resource.provisioners:
            if provisioner.when != when:
                continue

            logger.info(
                "Provisioner %s executing for %s",
                provisioner.name,
                resource.name,
            )

            if provisioner.fail:
                raise ProvisionerError(
                    f"Provisioner {provisioner.name} failed "
                    f"for {resource.name}"
                )

    def apply(self) -> None:
        workspace = self._workspace()
        order = DependencyGraph.order(workspace.resources)
        completed: list[str] = []

        try:
            for name in order:
                resource = workspace.resources[name]

                if resource.state == ResourceState.CREATED:
                    continue

                for dependency in resource.dependencies:
                    if workspace.resources[dependency].state not in (
                        ResourceState.CREATED,
                        ResourceState.UPDATED,
                        ResourceState.REPLACED,
                    ):
                        raise DependencyError(
                            f"Dependency {dependency} is not ready"
                        )

                resource.state = ResourceState.PLANNED

                try:
                    self._run_provisioners(resource, "create")
                except ProvisionerError:
                    resource.state = ResourceState.FAILED
                    raise

                resource.state = ResourceState.CREATED
                completed.append(name)

                logger.info("Created resource %s", name)
                self._record("resource_created", name)

            workspace.state_version += 1
            self.save_state()

        except Exception:
            logger.exception("Apply failed")

            # Successful independent resources remain represented in state.
            # Terraform does not promise transactional cloud rollback.
            workspace.state_version += 1
            self.save_state()
            raise

    def update_resource(
        self,
        name: str,
        new_attributes: dict[str, Any],
    ) -> Action:
        workspace = self._workspace()

        if name not in workspace.resources:
            raise ValidationError(f"Unknown resource: {name}")

        resource = workspace.resources[name]
        if resource.state != ResourceState.CREATED:
            raise TerraformError("Only created resources can be updated")

        changed = {
            key
            for key in set(resource.attributes) | set(new_attributes)
            if resource.attributes.get(key) != new_attributes.get(key)
        }

        effective = changed - resource.lifecycle.ignore_changes

        if not effective:
            return Action.NO_OP

        if resource.lifecycle.replace_triggered_by & effective:
            action = Action.REPLACE
        else:
            action = Action.UPDATE

        old_attributes = dict(resource.attributes)

        if action == Action.REPLACE:
            if resource.lifecycle.prevent_destroy:
                raise TerraformError(
                    f"Replacement blocked by prevent_destroy: {name}"
                )

            if resource.lifecycle.create_before_destroy:
                # Simulate creating a replacement before removing the old one.
                logger.info(
                    "Creating replacement before destroying %s",
                    name,
                )
            else:
                logger.info(
                    "Destroying old instance before replacement of %s",
                    name,
                )

        resource.attributes = dict(new_attributes)
        resource.state = (
            ResourceState.REPLACED
            if action == Action.REPLACE
            else ResourceState.UPDATED
        )

        self._record(
            "resource_updated",
            name,
            {"action": action.value, "changed": sorted(effective)},
        )

        return action

    def destroy_resource(self, name: str) -> None:
        workspace = self._workspace()

        if name not in workspace.resources:
            raise ValidationError(f"Unknown resource: {name}")

        resource = workspace.resources[name]

        if resource.lifecycle.prevent_destroy:
            raise TerraformError(
                f"Destruction prevented for resource {name}"
            )

        dependents = [
            candidate.name
            for candidate in workspace.resources.values()
            if name in candidate.dependencies
            and candidate.state != ResourceState.DESTROYED
        ]

        if dependents:
            raise DependencyError(
                f"Destroy dependents first: {dependents}"
            )

        resource.state = ResourceState.DESTROYED
        self._record("resource_destroyed", name)

    def destroy_all(self) -> None:
        workspace = self._workspace()
        order = DependencyGraph.order(workspace.resources)

        for name in reversed(order):
            resource = workspace.resources[name]

            if resource.state == ResourceState.DESTROYED:
                continue

            if resource.lifecycle.prevent_destroy:
                raise TerraformError(
                    f"Destruction prevented for {name}"
                )

            resource.state = ResourceState.DESTROYED
            self._record("resource_destroyed", name)

        workspace.state_version += 1
        self.save_state()

    def expand_dynamic_blocks(
        self,
        resource_name: str,
    ) -> dict[str, list[dict[str, Any]]]:
        workspace = self._workspace()

        if resource_name not in workspace.resources:
            raise ValidationError("Unknown resource")

        resource = workspace.resources[resource_name]

        return {
            block.block_name: block.expand()
            for block in resource.dynamic_blocks
        }

    def save_state(self) -> Path:
        workspace = self._workspace()

        # Serialize data only; never deserialize untrusted executable objects.
        document = {
            "workspace": workspace.name,
            "state_version": workspace.state_version,
            "resources": {
                name: {
                    "resource_type": resource.resource_type,
                    "attributes": resource.attributes,
                    "dependencies": sorted(resource.dependencies),
                    "state": resource.state.value,
                    "lifecycle": {
                        "create_before_destroy":
                            resource.lifecycle.create_before_destroy,
                        "prevent_destroy":
                            resource.lifecycle.prevent_destroy,
                        "ignore_changes":
                            sorted(resource.lifecycle.ignore_changes),
                        "replace_triggered_by":
                            sorted(resource.lifecycle.replace_triggered_by),
                    },
                }
                for name, resource in workspace.resources.items()
            },
            "outputs": workspace.outputs,
        }

        path = self.state_directory / f"{workspace.name}.tfstate.json"
        temporary = path.with_suffix(".tmp")

        temporary.write_text(
            json.dumps(document, indent=2, sort_keys=True),
            encoding="utf-8",
        )
        temporary.replace(path)

        self._record("state_saved", workspace.name)
        return path

    def _record(
        self,
        event: str,
        subject: str,
        details: dict[str, Any] | None = None,
    ) -> None:
        self.audit_log.append({
            "event": event,
            "subject": subject,
            "workspace": self.current_workspace,
            "details": details or {},
        })


def build_example(simulator: TerraformSimulator) -> None:
    simulator.create_workspace("development")
    simulator.create_workspace("production")

    simulator.select_workspace("development")

    simulator.add_resource(Resource(
        name="network",
        resource_type="aws_vpc",
        attributes={"cidr_block": "10.0.0.0/16"},
        lifecycle=Lifecycle(prevent_destroy=True),
    ))

    simulator.add_resource(Resource(
        name="subnet",
        resource_type="aws_subnet",
        attributes={"cidr_block": "10.0.1.0/24"},
        dependencies={"network"},
        lifecycle=Lifecycle(create_before_destroy=True),
    ))

    simulator.add_resource(Resource(
        name="application",
        resource_type="aws_instance",
        attributes={
            "instance_type": "t3.small",
            "environment": "development",
        },
        dependencies={"subnet"},
        lifecycle=Lifecycle(
            ignore_changes={"monitoring"},
            replace_triggered_by={"ami_id"},
        ),
        provisioners=[
            Provisioner(
                name="application-bootstrap",
                command="configure-application",
                when="create",
            )
        ],
        dynamic_blocks=[
            DynamicBlock(
                block_name="ingress",
                required_fields={"from_port", "to_port", "protocol"},
                entries=[
                    {
                        "from_port": 443,
                        "to_port": 443,
                        "protocol": "tcp",
                    },
                    {
                        "from_port": 22,
                        "to_port": 22,
                        "protocol": "tcp",
                    },
                ],
            )
        ],
    ))

    simulator._workspace().outputs["application_environment"] = (
        "development"
    )


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="terraform-lab-") as directory:
        simulator = TerraformSimulator(Path(directory))

        try:
            build_example(simulator)

            print("\nDEVELOPMENT PLAN")
            for item in simulator.plan():
                print(
                    f"{item.resource_name}: "
                    f"{item.action.value} - {item.reason}"
                )

            simulator.apply()

            print("\nEXPANDED DYNAMIC BLOCKS")
            print(json.dumps(
                simulator.expand_dynamic_blocks("application"),
                indent=2,
            ))

            print("\nLIFECYCLE UPDATE")
            action = simulator.update_resource(
                "application",
                {
                    "instance_type": "t3.medium",
                    "environment": "development",
                    "ami_id": "ami-2026",
                    "monitoring": True,
                },
            )
            print("Action:", action.value)

            print("\nPRODUCTION STATE ISOLATION")
            simulator.select_workspace("production")
            print("Production plan:", simulator.plan())

            print("\nSTATE FILES")
            print(sorted(path.name for path in Path(directory).iterdir()))

            print("\nAUDIT EVENTS")
            print(json.dumps(simulator.audit_log, indent=2))

            assert simulator.workspaces["development"].resources[
                "application"
            ].state == ResourceState.REPLACED

            assert not simulator.workspaces["production"].resources

            print("\nAll assertions passed.")

        except TerraformError as error:
            logger.error("Terraform simulation error: %s", error)
            return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
