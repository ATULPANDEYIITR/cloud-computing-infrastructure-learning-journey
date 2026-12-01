#!/usr/bin/env python3
"""
Kubernetes Storage Lifecycle Simulator

Models:
- PersistentVolumes (PV)
- PersistentVolumeClaims (PVC)
- StorageClasses
- StatefulSets
- Dynamic provisioning and static binding
- Access modes and capacity validation
- Reclaim policies
- Volume expansion
- Stateful pod identity and storage retention
- Failure handling and lifecycle transitions

Python 3.10+
No external dependencies.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from enum import Enum
from typing import Optional
import json
import logging
import re
import uuid


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)

logger = logging.getLogger("kubernetes-storage")


class StorageError(Exception):
    pass


class ValidationError(StorageError):
    pass


class ProvisioningError(StorageError):
    pass


class BindingError(StorageError):
    pass


class AccessMode(str, Enum):
    RWO = "ReadWriteOnce"
    ROX = "ReadOnlyMany"
    RWX = "ReadWriteMany"
    RWOP = "ReadWriteOncePod"


class VolumePhase(str, Enum):
    AVAILABLE = "Available"
    BOUND = "Bound"
    RELEASED = "Released"
    FAILED = "Failed"


class ClaimPhase(str, Enum):
    PENDING = "Pending"
    BOUND = "Bound"
    LOST = "Lost"


class ReclaimPolicy(str, Enum):
    RETAIN = "Retain"
    DELETE = "Delete"


class BindingMode(str, Enum):
    IMMEDIATE = "Immediate"
    WAIT_FOR_FIRST_CONSUMER = "WaitForFirstConsumer"


class StatefulSetPhase(str, Enum):
    RUNNING = "Running"
    PENDING = "Pending"
    FAILED = "Failed"


@dataclass
class StorageClass:
    name: str
    provisioner: str
    reclaim_policy: ReclaimPolicy = ReclaimPolicy.DELETE
    binding_mode: BindingMode = BindingMode.IMMEDIATE
    allow_expansion: bool = False
    parameters: dict[str, str] = field(default_factory=dict)

    def validate(self) -> None:
        validate_name(self.name)
        if not self.provisioner.strip():
            raise ValidationError("Storage provisioner is required.")


@dataclass
class PersistentVolume:
    name: str
    capacity_gi: int
    access_modes: set[AccessMode]
    storage_class: str
    reclaim_policy: ReclaimPolicy
    phase: VolumePhase = VolumePhase.AVAILABLE
    claim_ref: Optional[str] = None
    volume_id: str = field(default_factory=lambda: str(uuid.uuid4()))

    def validate(self) -> None:
        validate_name(self.name)

        if self.capacity_gi <= 0:
            raise ValidationError("Volume capacity must be positive.")

        if not self.access_modes:
            raise ValidationError("At least one access mode is required.")

        validate_name(self.storage_class)


@dataclass
class PersistentVolumeClaim:
    name: str
    namespace: str
    requested_gi: int
    access_modes: set[AccessMode]
    storage_class: Optional[str]
    phase: ClaimPhase = ClaimPhase.PENDING
    volume_name: Optional[str] = None

    @property
    def key(self) -> str:
        return f"{self.namespace}/{self.name}"

    def validate(self) -> None:
        validate_name(self.name)
        validate_name(self.namespace)

        if self.requested_gi <= 0:
            raise ValidationError("Requested storage must be positive.")

        if not self.access_modes:
            raise ValidationError("A claim needs at least one access mode.")

        if self.storage_class is not None:
            validate_name(self.storage_class)


@dataclass
class StatefulSet:
    name: str
    namespace: str
    replicas: int
    volume_claim_template: PersistentVolumeClaim
    phase: StatefulSetPhase = StatefulSetPhase.PENDING
    ready_replicas: int = 0

    def validate(self) -> None:
        validate_name(self.name)
        validate_name(self.namespace)

        if self.replicas < 0 or self.replicas > 1000:
            raise ValidationError("Replicas must be between 0 and 1000.")


def validate_name(value: str) -> None:
    if not re.fullmatch(
        r"[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?",
        value
    ):
        raise ValidationError(f"Invalid Kubernetes-style name: {value}")


class StorageCluster:

    def __init__(self):
        self.storage_classes: dict[str, StorageClass] = {}
        self.volumes: dict[str, PersistentVolume] = {}
        self.claims: dict[str, PersistentVolumeClaim] = {}
        self.stateful_sets: dict[str, StatefulSet] = {}
        self.events: list[dict] = []

    def record_event(self, event_type: str, message: str) -> None:
        self.events.append({
            "type": event_type,
            "message": message
        })
        logger.info("%s: %s", event_type, message)

    def add_storage_class(self, storage_class: StorageClass) -> None:
        storage_class.validate()

        if storage_class.name in self.storage_classes:
            raise ValidationError("StorageClass already exists.")

        self.storage_classes[storage_class.name] = storage_class

        self.record_event(
            "StorageClassCreated",
            storage_class.name
        )

    def create_volume(self, volume: PersistentVolume) -> None:
        volume.validate()

        if volume.name in self.volumes:
            raise ValidationError("PersistentVolume already exists.")

        if volume.storage_class not in self.storage_classes:
            raise ValidationError("Unknown StorageClass.")

        self.volumes[volume.name] = volume

        self.record_event(
            "PersistentVolumeCreated",
            volume.name
        )

    def create_claim(self, claim: PersistentVolumeClaim) -> None:
        claim.validate()

        if claim.key in self.claims:
            raise ValidationError("PersistentVolumeClaim already exists.")

        if claim.storage_class is not None:
            if claim.storage_class not in self.storage_classes:
                raise ValidationError("Unknown StorageClass.")

        self.claims[claim.key] = claim

        self.record_event(
            "PersistentVolumeClaimCreated",
            claim.key
        )

        if claim.storage_class is not None:
            storage_class = self.storage_classes[claim.storage_class]

            if storage_class.binding_mode == BindingMode.IMMEDIATE:
                self.bind_or_provision(claim)

    @staticmethod
    def compatible(
        volume: PersistentVolume,
        claim: PersistentVolumeClaim
    ) -> bool:
        return (
            volume.phase == VolumePhase.AVAILABLE
            and volume.capacity_gi >= claim.requested_gi
            and claim.access_modes.issubset(volume.access_modes)
            and volume.storage_class == claim.storage_class
        )

    def bind_or_provision(
        self,
        claim: PersistentVolumeClaim
    ) -> None:
        if claim.phase != ClaimPhase.PENDING:
            raise BindingError("Only pending claims can be bound.")

        candidates = sorted(
            (
                volume
                for volume in self.volumes.values()
                if self.compatible(volume, claim)
            ),
            key=lambda volume: (
                volume.capacity_gi,
                volume.name
            )
        )

        if candidates:
            self.bind(claim, candidates[0])
            return

        if claim.storage_class is None:
            self.record_event(
                "ClaimPending",
                f"No matching static volume for {claim.key}"
            )
            return

        storage_class = self.storage_classes[claim.storage_class]

        if storage_class.binding_mode == BindingMode.WAIT_FOR_FIRST_CONSUMER:
            self.record_event(
                "ProvisioningDeferred",
                claim.key
            )
            return

        self.provision(claim, storage_class)

    def bind(
        self,
        claim: PersistentVolumeClaim,
        volume: PersistentVolume
    ) -> None:
        if not self.compatible(volume, claim):
            raise BindingError("Volume is incompatible with claim.")

        volume.phase = VolumePhase.BOUND
        volume.claim_ref = claim.key

        claim.phase = ClaimPhase.BOUND
        claim.volume_name = volume.name

        self.record_event(
            "VolumeBound",
            f"{claim.key} -> {volume.name}"
        )

    def provision(
        self,
        claim: PersistentVolumeClaim,
        storage_class: StorageClass
    ) -> None:
        if storage_class.provisioner == "kubernetes.io/no-provisioner":
            raise ProvisioningError(
                "Static provisioning is required for this StorageClass."
            )

        volume_name = f"dynamic-{uuid.uuid4().hex[:12]}"

        volume = PersistentVolume(
            name=volume_name,
            capacity_gi=claim.requested_gi,
            access_modes=set(claim.access_modes),
            storage_class=storage_class.name,
            reclaim_policy=storage_class.reclaim_policy
        )

        self.create_volume(volume)
        self.bind(claim, volume)

        self.record_event(
            "DynamicProvisioningCompleted",
            volume_name
        )

    def schedule_claim(self, claim_key: str) -> None:
        claim = self.claims.get(claim_key)

        if claim is None:
            raise StorageError("Claim does not exist.")

        if claim.phase == ClaimPhase.BOUND:
            return

        if claim.storage_class is None:
            self.bind_or_provision(claim)
            return

        storage_class = self.storage_classes[claim.storage_class]

        if storage_class.binding_mode == BindingMode.WAIT_FOR_FIRST_CONSUMER:
            self.bind_or_provision(claim)

    def expand_claim(
        self,
        claim_key: str,
        new_capacity_gi: int
    ) -> None:
        claim = self.claims.get(claim_key)

        if claim is None or claim.phase != ClaimPhase.BOUND:
            raise StorageError("Only bound claims can be expanded.")

        if new_capacity_gi <= claim.requested_gi:
            raise ValidationError(
                "New capacity must exceed current capacity."
            )

        storage_class = self.storage_classes[claim.storage_class]

        if not storage_class.allow_expansion:
            raise StorageError("StorageClass does not allow expansion.")

        volume = self.volumes[claim.volume_name]

        volume.capacity_gi = new_capacity_gi
        claim.requested_gi = new_capacity_gi

        self.record_event(
            "VolumeExpanded",
            f"{claim_key}: {new_capacity_gi}Gi"
        )

    def delete_claim(self, claim_key: str) -> None:
        claim = self.claims.get(claim_key)

        if claim is None:
            raise StorageError("Claim does not exist.")

        if claim.phase == ClaimPhase.BOUND:
            volume = self.volumes[claim.volume_name]

            volume.claim_ref = None

            if volume.reclaim_policy == ReclaimPolicy.DELETE:
                volume.phase = VolumePhase.FAILED
                del self.volumes[volume.name]

                self.record_event(
                    "VolumeDeleted",
                    volume.name
                )
            else:
                volume.phase = VolumePhase.RELEASED

                self.record_event(
                    "VolumeRetained",
                    volume.name
                )

        del self.claims[claim_key]

        self.record_event(
            "ClaimDeleted",
            claim_key
        )

    def create_stateful_set(self, stateful_set: StatefulSet) -> None:
        stateful_set.validate()

        key = f"{stateful_set.namespace}/{stateful_set.name}"

        if key in self.stateful_sets:
            raise ValidationError("StatefulSet already exists.")

        self.stateful_sets[key] = stateful_set

        self.record_event("StatefulSetCreated", key)

        try:
            for ordinal in range(stateful_set.replicas):
                claim = stateful_set.volume_claim_template

                claim_name = f"{stateful_set.name}-{ordinal}"

                individual_claim = PersistentVolumeClaim(
                    name=claim_name,
                    namespace=stateful_set.namespace,
                    requested_gi=claim.requested_gi,
                    access_modes=set(claim.access_modes),
                    storage_class=claim.storage_class
                )

                self.create_claim(individual_claim)

                if (
                    individual_claim.phase == ClaimPhase.PENDING
                    and individual_claim.storage_class is not None
                ):
                    self.schedule_claim(individual_claim.key)

                if individual_claim.phase != ClaimPhase.BOUND:
                    stateful_set.phase = StatefulSetPhase.PENDING

                    self.record_event(
                        "StatefulPodPending",
                        claim_name
                    )
                    return

                stateful_set.ready_replicas += 1

            stateful_set.phase = StatefulSetPhase.RUNNING

        except StorageError:
            stateful_set.phase = StatefulSetPhase.FAILED
            raise

    def delete_stateful_set(self, key: str) -> None:
        stateful_set = self.stateful_sets.pop(key, None)

        if stateful_set is None:
            raise StorageError("StatefulSet does not exist.")

        # StatefulSet deletion does not automatically delete PVCs.
        self.record_event(
            "StatefulSetDeleted",
            f"{key}; PVCs retained"
        )

    def report(self) -> dict:
        return {
            "storage_classes": len(self.storage_classes),
            "persistent_volumes": {
                phase.value: sum(
                    volume.phase == phase
                    for volume in self.volumes.values()
                )
                for phase in VolumePhase
            },
            "claims": {
                phase.value: sum(
                    claim.phase == phase
                    for claim in self.claims.values()
                )
                for phase in ClaimPhase
            },
            "stateful_sets": {
                key: {
                    "phase": item.phase.value,
                    "replicas": item.replicas,
                    "ready_replicas": item.ready_replicas
                }
                for key, item in self.stateful_sets.items()
            },
            "events": self.events
        }


def run_demo() -> None:
    cluster = StorageCluster()

    cluster.add_storage_class(
        StorageClass(
            name="fast-ssd",
            provisioner="example.csi.storage.k8s.io",
            reclaim_policy=ReclaimPolicy.DELETE,
            binding_mode=BindingMode.IMMEDIATE,
            allow_expansion=True,
            parameters={
                "type": "ssd",
                "encrypted": "true"
            }
        )
    )

    cluster.add_storage_class(
        StorageClass(
            name="retained-storage",
            provisioner="example.csi.storage.k8s.io",
            reclaim_policy=ReclaimPolicy.RETAIN,
            binding_mode=BindingMode.WAIT_FOR_FIRST_CONSUMER,
            allow_expansion=True
        )
    )

    # Static volume provisioning.
    cluster.create_volume(
        PersistentVolume(
            name="static-pv-01",
            capacity_gi=100,
            access_modes={AccessMode.RWO},
            storage_class="fast-ssd",
            reclaim_policy=ReclaimPolicy.RETAIN
        )
    )

    static_claim = PersistentVolumeClaim(
        name="database-backup",
        namespace="production",
        requested_gi=50,
        access_modes={AccessMode.RWO},
        storage_class="fast-ssd"
    )

    cluster.create_claim(static_claim)

    assert static_claim.phase == ClaimPhase.BOUND
    assert static_claim.volume_name == "static-pv-01"

    # Dynamic provisioning for StatefulSet replicas.
    template = PersistentVolumeClaim(
        name="data",
        namespace="production",
        requested_gi=20,
        access_modes={AccessMode.RWO},
        storage_class="fast-ssd"
    )

    stateful_set = StatefulSet(
        name="postgres",
        namespace="production",
        replicas=3,
        volume_claim_template=template
    )

    cluster.create_stateful_set(stateful_set)

    assert stateful_set.phase == StatefulSetPhase.RUNNING
    assert stateful_set.ready_replicas == 3

    # Each ordinal receives its own persistent claim.
    for ordinal in range(3):
        claim_key = f"production/postgres-{ordinal}"
        assert cluster.claims[claim_key].phase == ClaimPhase.BOUND

    # Expansion.
    cluster.expand_claim(
        "production/postgres-0",
        40
    )

    assert cluster.claims[
        "production/postgres-0"
    ].requested_gi == 40

    # Deleting the StatefulSet preserves its PVCs.
    cluster.delete_stateful_set("production/postgres")

    assert "production/postgres-0" in cluster.claims

    # Retain policy preserves the underlying PV.
    cluster.delete_claim("production/database-backup")

    assert "static-pv-01" in cluster.volumes
    assert cluster.volumes["static-pv-01"].phase == VolumePhase.RELEASED

    # Invalid capacity is rejected.
    try:
        PersistentVolume(
            name="invalid-volume",
            capacity_gi=0,
            access_modes={AccessMode.RWO},
            storage_class="fast-ssd",
            reclaim_policy=ReclaimPolicy.DELETE
        ).validate()
    except ValidationError as error:
        logger.info("Expected validation failure: %s", error)

    print(json.dumps(cluster.report(), indent=2))


if __name__ == "__main__":
    run_demo()
