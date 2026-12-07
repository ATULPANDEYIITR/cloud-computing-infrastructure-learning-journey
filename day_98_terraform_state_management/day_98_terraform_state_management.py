#!/usr/bin/env python3
"""
Terraform State Management Simulator

Demonstrates:
- Terraform state files and resource tracking
- Local and remote-style state backends
- State lineage and serial numbers
- State locking and concurrent operations
- Workspace isolation
- State snapshots and recovery
- State integrity validation
- Sensitive state handling
- Atomic persistence
- Collaboration and optimistic concurrency

Python 3.10+
Standard library only.
"""

from __future__ import annotations

import copy
import hashlib
import json
import logging
import os
import tempfile
import threading
import time
import uuid

from dataclasses import dataclass, field
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path
from typing import Any, Optional


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s"
)

logger = logging.getLogger("terraform-state")


class StateError(Exception):
    """Base exception for state management."""


class LockError(StateError):
    """Raised when state locking fails."""


class IntegrityError(StateError):
    """Raised when state integrity validation fails."""


class VersionConflict(StateError):
    """Raised when a stale state update is attempted."""


class AccessDenied(StateError):
    """Raised when an operation is not authorized."""


class Operation(Enum):
    READ = "read"
    WRITE = "write"
    DELETE = "delete"


@dataclass
class Resource:
    address: str
    resource_type: str
    name: str
    attributes: dict[str, Any]
    sensitive_attributes: set[str] = field(default_factory=set)

    def __post_init__(self) -> None:
        if not self.address or not self.resource_type or not self.name:
            raise ValueError("Resource identity fields cannot be empty.")

        if not isinstance(self.attributes, dict):
            raise ValueError("Resource attributes must be a dictionary.")

        if not self.sensitive_attributes.issubset(self.attributes.keys()):
            raise ValueError("Sensitive attributes must exist in attributes.")

    def public_view(self) -> dict[str, Any]:
        result = copy.deepcopy(self.attributes)

        for key in self.sensitive_attributes:
            result[key] = "[REDACTED]"

        return {
            "address": self.address,
            "type": self.resource_type,
            "name": self.name,
            "attributes": result
        }

    def serialize(self) -> dict[str, Any]:
        return {
            "address": self.address,
            "type": self.resource_type,
            "name": self.name,
            "attributes": copy.deepcopy(self.attributes),
            "sensitive_attributes": sorted(self.sensitive_attributes)
        }

    @classmethod
    def deserialize(cls, data: dict[str, Any]) -> Resource:
        return cls(
            address=data["address"],
            resource_type=data["type"],
            name=data["name"],
            attributes=data["attributes"],
            sensitive_attributes=set(data.get("sensitive_attributes", []))
        )


@dataclass
class StateSnapshot:
    snapshot_id: str
    created_at: str
    serial: int
    lineage: str
    checksum: str
    state: dict[str, Any]


@dataclass
class LockRecord:
    lock_id: str
    owner: str
    operation: str
    acquired_at: float


class StateLock:
    """Thread-safe lock with ownership verification."""

    def __init__(self) -> None:
        self._mutex = threading.Lock()
        self._record: Optional[LockRecord] = None

    def acquire(self, owner: str, operation: str) -> str:
        if not owner:
            raise LockError("Lock owner cannot be empty.")

        if not self._mutex.acquire(blocking=False):
            raise LockError("State is already locked.")

        lock_id = str(uuid.uuid4())

        self._record = LockRecord(
            lock_id=lock_id,
            owner=owner,
            operation=operation,
            acquired_at=time.time()
        )

        logger.info("Lock acquired by %s", owner)
        return lock_id

    def release(self, lock_id: str) -> None:
        if self._record is None:
            raise LockError("State is not locked.")

        if self._record.lock_id != lock_id:
            raise LockError("Invalid lock ownership.")

        self._record = None
        self._mutex.release()

        logger.info("State lock released.")

    def inspect(self) -> Optional[dict[str, Any]]:
        if self._record is None:
            return None

        return {
            "lock_id": self._record.lock_id,
            "owner": self._record.owner,
            "operation": self._record.operation,
            "acquired_at": self._record.acquired_at
        }


class StateManager:
    """Manages Terraform-style state with version control."""

    FORMAT_VERSION = "1.0"

    def __init__(
        self,
        workspace: str,
        storage_directory: Path,
        owner: str
    ) -> None:

        if not workspace.strip() or not owner.strip():
            raise ValueError("Workspace and owner are required.")

        self.workspace = workspace
        self.owner = owner

        self.directory = storage_directory / workspace
        self.directory.mkdir(parents=True, exist_ok=True)

        self.state_file = self.directory / "terraform.tfstate"

        self.lock = StateLock()
        self._mutex = threading.RLock()

        self.resources: dict[str, Resource] = {}
        self.serial = 0
        self.lineage = str(uuid.uuid4())
        self.snapshots: list[StateSnapshot] = []

        self._load_or_initialize()

    def _payload(self) -> dict[str, Any]:
        return {
            "version": 4,
            "terraform_version": self.FORMAT_VERSION,
            "serial": self.serial,
            "lineage": self.lineage,
            "workspace": self.workspace,
            "resources": [
                resource.serialize()
                for resource in sorted(
                    self.resources.values(),
                    key=lambda item: item.address
                )
            ]
        }

    @staticmethod
    def _checksum(payload: dict[str, Any]) -> str:
        encoded = json.dumps(
            payload,
            sort_keys=True,
            separators=(",", ":")
        ).encode("utf-8")

        return hashlib.sha256(encoded).hexdigest()

    def _load_or_initialize(self) -> None:
        if not self.state_file.exists():
            self._persist()
            return

        try:
            with self.state_file.open("r", encoding="utf-8") as file:
                payload = json.load(file)

            if payload["workspace"] != self.workspace:
                raise IntegrityError("Workspace mismatch.")

            self.serial = int(payload["serial"])
            self.lineage = payload["lineage"]

            self.resources = {
                item["address"]: Resource.deserialize(item)
                for item in payload["resources"]
            }

            self.validate()

        except (KeyError, TypeError, ValueError, json.JSONDecodeError) as exc:
            raise IntegrityError(
                f"Cannot load state file: {exc}"
            ) from exc

    def _persist(self) -> None:
        payload = self._payload()

        # Atomic replacement prevents readers from observing partial JSON.
        descriptor, temporary_name = tempfile.mkstemp(
            prefix="state-",
            suffix=".tmp",
            dir=self.directory
        )

        try:
            with os.fdopen(
                descriptor,
                "w",
                encoding="utf-8"
            ) as file:

                json.dump(payload, file, indent=2, sort_keys=True)
                file.flush()
                os.fsync(file.fileno())

            os.replace(temporary_name, self.state_file)

        except Exception:
            if os.path.exists(temporary_name):
                os.unlink(temporary_name)
            raise

    def validate(self) -> bool:
        if self.serial < 0:
            raise IntegrityError("Negative serial number.")

        if not self.lineage:
            raise IntegrityError("Missing state lineage.")

        for address, resource in self.resources.items():
            if address != resource.address:
                raise IntegrityError("Resource address mismatch.")

            if not address.startswith("module.") and not address.startswith(
                "data."
            ) and "." not in address:
                raise IntegrityError("Invalid resource address.")

        return True

    def _authorize(self, operation: Operation) -> None:
        if operation not in Operation:
            raise AccessDenied("Unsupported operation.")

    def _commit(self) -> None:
        self.validate()
        self.serial += 1

        try:
            self._persist()
        except Exception:
            self.serial -= 1
            raise

    def add_resource(self, resource: Resource) -> None:
        token = self.lock.acquire(self.owner, "apply")

        try:
            with self._mutex:
                if resource.address in self.resources:
                    raise StateError("Resource already exists.")

                self.resources[resource.address] = resource

                try:
                    self._commit()
                except Exception:
                    del self.resources[resource.address]
                    raise

                logger.info("Resource added: %s", resource.address)

        finally:
            self.lock.release(token)

    def update_resource(
        self,
        address: str,
        attributes: dict[str, Any],
        expected_serial: int
    ) -> None:

        token = self.lock.acquire(self.owner, "update")

        try:
            with self._mutex:
                if expected_serial != self.serial:
                    raise VersionConflict("State serial has changed.")

                if address not in self.resources:
                    raise StateError("Resource does not exist.")

                previous = self.resources[address]

                updated = Resource(
                    address=previous.address,
                    resource_type=previous.resource_type,
                    name=previous.name,
                    attributes=attributes,
                    sensitive_attributes=previous.sensitive_attributes
                )

                self.resources[address] = updated

                try:
                    self._commit()
                except Exception:
                    self.resources[address] = previous
                    raise

        finally:
            self.lock.release(token)

    def remove_resource(self, address: str) -> None:
        token = self.lock.acquire(self.owner, "remove")

        try:
            with self._mutex:
                if address not in self.resources:
                    raise StateError("Unknown resource.")

                previous = self.resources.pop(address)

                try:
                    self._commit()
                except Exception:
                    self.resources[address] = previous
                    raise

        finally:
            self.lock.release(token)

    def snapshot(self) -> StateSnapshot:
        with self._mutex:
            payload = self._payload()

            snapshot = StateSnapshot(
                snapshot_id=str(uuid.uuid4()),
                created_at=datetime.now(timezone.utc).isoformat(),
                serial=self.serial,
                lineage=self.lineage,
                checksum=self._checksum(payload),
                state=copy.deepcopy(payload)
            )

            self.snapshots.append(snapshot)
            return snapshot

    def restore(self, snapshot_id: str) -> None:
        token = self.lock.acquire(self.owner, "restore")

        try:
            with self._mutex:
                snapshot = next(
                    (
                        item for item in self.snapshots
                        if item.snapshot_id == snapshot_id
                    ),
                    None
                )

                if snapshot is None:
                    raise StateError("Snapshot not found.")

                if snapshot.lineage != self.lineage:
                    raise IntegrityError("Snapshot lineage mismatch.")

                if self._checksum(snapshot.state) != snapshot.checksum:
                    raise IntegrityError("Snapshot checksum mismatch.")

                old_resources = self.resources
                old_serial = self.serial

                self.resources = {
                    item["address"]: Resource.deserialize(item)
                    for item in snapshot.state["resources"]
                }

                self.serial = old_serial

                try:
                    # Restoration is a new state revision, not a rewind.
                    self._commit()
                except Exception:
                    self.resources = old_resources
                    self.serial = old_serial
                    raise

                logger.info("Snapshot restored: %s", snapshot_id)

        finally:
            self.lock.release(token)

    def pull(self) -> dict[str, Any]:
        with self._mutex:
            return copy.deepcopy(self._payload())

    def inspect(self) -> dict[str, Any]:
        with self._mutex:
            return {
                "workspace": self.workspace,
                "serial": self.serial,
                "lineage": self.lineage,
                "resource_count": len(self.resources),
                "lock": self.lock.inspect(),
                "resources": [
                    resource.public_view()
                    for resource in self.resources.values()
                ]
            }

    def export_backup(self, destination: Path) -> str:
        with self._mutex:
            payload = self._payload()
            checksum = self._checksum(payload)

            backup = {
                "state": payload,
                "checksum": checksum,
                "created_at": datetime.now(timezone.utc).isoformat()
            }

            # Exclusive creation prevents accidental backup overwrites.
            with destination.open("x", encoding="utf-8") as file:
                json.dump(backup, file, indent=2)

            return checksum


class RemoteStateBackend:
    """
    Demonstrates a remote-state abstraction.

    The directory is a local simulation, not a production cloud backend.
    """

    def __init__(self, root: Path) -> None:
        self.root = root
        self.root.mkdir(parents=True, exist_ok=True)

    def create_workspace(
        self,
        workspace: str,
        owner: str
    ) -> StateManager:

        return StateManager(
            workspace=workspace,
            storage_directory=self.root,
            owner=owner
        )


def run_tests(manager: StateManager) -> None:
    assert manager.validate()
    assert manager.serial == 0

    first = Resource(
        address="aws_instance.application",
        resource_type="aws_instance",
        name="application",
        attributes={
            "id": "i-123456",
            "instance_type": "t3.medium",
            "private_ip": "10.0.1.20",
            "password": "example-secret"
        },
        sensitive_attributes={"password"}
    )

    manager.add_resource(first)

    assert manager.serial == 1
    assert manager.inspect()["resource_count"] == 1

    snapshot = manager.snapshot()

    manager.update_resource(
        address="aws_instance.application",
        attributes={
            "id": "i-123456",
            "instance_type": "t3.large",
            "private_ip": "10.0.1.20",
            "password": "updated-secret"
        },
        expected_serial=manager.serial
    )

    assert manager.serial == 2

    try:
        manager.update_resource(
            "aws_instance.application",
            {"instance_type": "t3.small", "password": "secret"},
            expected_serial=1
        )
        raise AssertionError("Stale update should fail.")
    except VersionConflict:
        logger.info("Stale update correctly rejected.")

    manager.restore(snapshot.snapshot_id)

    assert manager.serial == 3
    assert manager.resources[
        "aws_instance.application"
    ].attributes["instance_type"] == "t3.medium"

    public_resource = manager.inspect()["resources"][0]

    assert public_resource["attributes"]["password"] == "[REDACTED]"

    manager.remove_resource("aws_instance.application")

    assert manager.serial == 4
    assert len(manager.resources) == 0

    logger.info("All tests passed.")


def main() -> None:
    with tempfile.TemporaryDirectory(
        prefix="terraform-state-"
    ) as temporary_directory:

        backend = RemoteStateBackend(Path(temporary_directory))

        development = backend.create_workspace(
            workspace="development",
            owner="developer-01"
        )

        production = backend.create_workspace(
            workspace="production",
            owner="deployment-service"
        )

        development.add_resource(
            Resource(
                address="aws_s3_bucket.application",
                resource_type="aws_s3_bucket",
                name="application",
                attributes={
                    "bucket": "application-development",
                    "region": "ap-south-1",
                    "versioning": True
                }
            )
        )

        assert production.serial == 0
        assert development.serial == 1

        print("\nDEVELOPMENT STATE")
        print(json.dumps(development.inspect(), indent=2))

        print("\nPRODUCTION STATE")
        print(json.dumps(production.inspect(), indent=2))

        run_tests(
            backend.create_workspace(
                workspace="testing",
                owner="test-runner"
            )
        )


if __name__ == "__main__":
    main()
