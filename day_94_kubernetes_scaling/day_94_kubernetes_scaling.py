#!/usr/bin/env python3
"""
Kubernetes Scaling and Resource Management Simulator

Implements:
- Horizontal Pod Autoscaler (HPA)
- Vertical Pod Autoscaler (VPA)
- Cluster Autoscaler (CA)
- CPU and memory requests and limits
- Scheduling and resource capacity validation
- Scaling policies and stabilization
- Resource pressure and OOM simulation
- Metrics validation and operational reporting

Python 3.10+
Standard library only.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from enum import Enum
from math import ceil
from typing import Optional


class ScalingError(Exception):
    """Base exception for scaling operations."""


class ValidationError(ScalingError):
    """Invalid resource or scaling configuration."""


class SchedulingError(ScalingError):
    """Insufficient cluster capacity."""


class PodState(Enum):
    PENDING = "Pending"
    RUNNING = "Running"
    OOM_KILLED = "OOMKilled"
    UNSCHEDULABLE = "Unschedulable"


@dataclass(frozen=True)
class ResourceVector:
    cpu_millicores: int
    memory_mib: int

    def __post_init__(self):
        if self.cpu_millicores < 0 or self.memory_mib < 0:
            raise ValidationError("Resource quantities cannot be negative.")

    def __add__(self, other: ResourceVector) -> ResourceVector:
        return ResourceVector(
            self.cpu_millicores + other.cpu_millicores,
            self.memory_mib + other.memory_mib
        )

    def fits(self, capacity: ResourceVector) -> bool:
        return (
            self.cpu_millicores <= capacity.cpu_millicores
            and self.memory_mib <= capacity.memory_mib
        )


@dataclass
class ResourceConfiguration:
    requests: ResourceVector
    limits: ResourceVector

    def validate(self):
        if self.requests.cpu_millicores <= 0:
            raise ValidationError("CPU request must be positive.")

        if self.requests.memory_mib <= 0:
            raise ValidationError("Memory request must be positive.")

        if not self.requests.fits(self.limits):
            raise ValidationError("Resource requests cannot exceed limits.")


@dataclass
class Pod:
    pod_id: str
    resources: ResourceConfiguration
    state: PodState = PodState.PENDING
    actual_cpu_millicores: int = 0
    actual_memory_mib: int = 0

    def evaluate_runtime(self):
        self.resources.validate()

        if self.actual_memory_mib > self.resources.limits.memory_mib:
            self.state = PodState.OOM_KILLED
        else:
            self.state = PodState.RUNNING

        return self.state


@dataclass
class Node:
    node_id: str
    capacity: ResourceVector
    allocatable: ResourceVector
    pods: list[Pod] = field(default_factory=list)

    def allocated(self) -> ResourceVector:
        result = ResourceVector(0, 0)

        for pod in self.pods:
            result += pod.resources.requests

        return result

    def can_schedule(self, pod: Pod) -> bool:
        current = self.allocated()
        requested = pod.resources.requests

        return (
            current.cpu_millicores + requested.cpu_millicores
            <= self.allocatable.cpu_millicores
            and
            current.memory_mib + requested.memory_mib
            <= self.allocatable.memory_mib
        )

    def schedule(self, pod: Pod) -> bool:
        if not self.can_schedule(pod):
            return False

        self.pods.append(pod)
        pod.state = PodState.RUNNING
        return True


@dataclass
class HorizontalPodAutoscaler:
    minimum: int
    maximum: int
    target_cpu_utilization: float
    target_memory_utilization: Optional[float] = None

    def __post_init__(self):
        if self.minimum < 1 or self.maximum < self.minimum:
            raise ValidationError("Invalid HPA replica boundaries.")

        if not 1 <= self.target_cpu_utilization <= 100:
            raise ValidationError("CPU target must be between 1 and 100.")

        if self.target_memory_utilization is not None:
            if not 1 <= self.target_memory_utilization <= 100:
                raise ValidationError("Memory target must be between 1 and 100.")

    def calculate_replicas(
        self,
        current_replicas: int,
        average_cpu: float,
        average_memory: Optional[float] = None
    ) -> int:
        """
        HPA recommendation:
        ceil(current replicas * current utilization / target utilization).

        When multiple metrics are configured, the largest recommendation
        is selected.
        """
        if current_replicas < 1:
            raise ValidationError("Current replicas must be positive.")

        if not 0 <= average_cpu <= 10000:
            raise ValidationError("Invalid CPU utilization metric.")

        cpu_recommendation = ceil(
            current_replicas * average_cpu / self.target_cpu_utilization
        )

        recommendations = [cpu_recommendation]

        if self.target_memory_utilization is not None:
            if average_memory is None or not 0 <= average_memory <= 10000:
                raise ValidationError("Valid memory metrics are required.")

            recommendations.append(
                ceil(
                    current_replicas
                    * average_memory
                    / self.target_memory_utilization
                )
            )

        return max(
            self.minimum,
            min(self.maximum, max(recommendations))
        )


@dataclass
class VerticalPodAutoscaler:
    minimum_cpu: int
    maximum_cpu: int
    minimum_memory: int
    maximum_memory: int

    def recommend(
        self,
        observed_cpu: int,
        observed_memory: int,
        safety_factor: float = 1.20
    ) -> ResourceVector:
        if observed_cpu < 0 or observed_memory < 0:
            raise ValidationError("Observed usage cannot be negative.")

        if safety_factor < 1:
            raise ValidationError("Safety factor must be at least 1.")

        cpu = ceil(observed_cpu * safety_factor)
        memory = ceil(observed_memory * safety_factor)

        return ResourceVector(
            max(self.minimum_cpu, min(self.maximum_cpu, cpu)),
            max(self.minimum_memory, min(self.maximum_memory, memory))
        )


@dataclass
class ClusterAutoscaler:
    minimum_nodes: int
    maximum_nodes: int
    nodes: list[Node] = field(default_factory=list)

    def __post_init__(self):
        if self.minimum_nodes < 1:
            raise ValidationError("At least one node is required.")

        if self.maximum_nodes < self.minimum_nodes:
            raise ValidationError("Invalid node boundaries.")

    def add_node(self, node: Node):
        if len(self.nodes) >= self.maximum_nodes:
            raise ScalingError("Maximum cluster size reached.")

        self.nodes.append(node)

    def remove_empty_node(self) -> bool:
        if len(self.nodes) <= self.minimum_nodes:
            return False

        for index, node in enumerate(self.nodes):
            if not node.pods:
                self.nodes.pop(index)
                return True

        return False

    def schedule_pods(self, pending: list[Pod]) -> list[Pod]:
        unscheduled = []

        for pod in pending:
            scheduled = False

            for node in self.nodes:
                if node.schedule(pod):
                    scheduled = True
                    break

            if not scheduled:
                unscheduled.append(pod)

        return unscheduled

    def scale_for_pending(self, pending: list[Pod]) -> int:
        """
        Adds nodes until pending pods fit or maximum node capacity is reached.
        Uses first-fit scheduling.
        """
        added = 0
        unscheduled = list(pending)

        while unscheduled and len(self.nodes) < self.maximum_nodes:
            template = self.nodes[0]

            new_node = Node(
                node_id=f"node-{len(self.nodes) + 1}",
                capacity=template.capacity,
                allocatable=template.allocatable
            )

            self.add_node(new_node)
            added += 1
            unscheduled = self.schedule_pods(unscheduled)

        return added


class KubernetesCluster:
    def __init__(self):
        self.nodes: dict[str, Node] = {}
        self.events: list[str] = []

    def register_node(self, node: Node):
        if node.node_id in self.nodes:
            raise ValidationError("Duplicate node identifier.")

        self.nodes[node.node_id] = node

    def deploy(self, pod: Pod) -> bool:
        pod.resources.validate()

        for node in self.nodes.values():
            if node.schedule(pod):
                self.events.append(
                    f"{pod.pod_id} scheduled on {node.node_id}"
                )
                return True

        pod.state = PodState.UNSCHEDULABLE
        self.events.append(f"{pod.pod_id} is unschedulable")
        return False

    def report(self):
        print("\nCLUSTER REPORT")
        print("-" * 60)

        for node in self.nodes.values():
            allocated = node.allocated()

            print(
                f"{node.node_id}: "
                f"{len(node.pods)} pods | "
                f"CPU {allocated.cpu_millicores}/"
                f"{node.allocatable.cpu_millicores}m | "
                f"Memory {allocated.memory_mib}/"
                f"{node.allocatable.memory_mib}Mi"
            )

        for event in self.events:
            print("EVENT:", event)


def demonstrate():
    print("KUBERNETES SCALING SIMULATOR")
    print("=" * 60)

    resources = ResourceConfiguration(
        requests=ResourceVector(250, 256),
        limits=ResourceVector(1000, 512)
    )

    resources.validate()

    # 1. Horizontal scaling.
    hpa = HorizontalPodAutoscaler(
        minimum=2,
        maximum=10,
        target_cpu_utilization=60,
        target_memory_utilization=75
    )

    replicas = hpa.calculate_replicas(
        current_replicas=3,
        average_cpu=90,
        average_memory=80
    )

    print("\n1. HORIZONTAL POD AUTOSCALER")
    print("Current replicas: 3")
    print("Recommended replicas:", replicas)

    # 2. Vertical scaling.
    vpa = VerticalPodAutoscaler(
        minimum_cpu=100,
        maximum_cpu=2000,
        minimum_memory=128,
        maximum_memory=4096
    )

    recommendation = vpa.recommend(
        observed_cpu=450,
        observed_memory=700,
        safety_factor=1.20
    )

    print("\n2. VERTICAL POD AUTOSCALER")
    print("Recommended CPU:", recommendation.cpu_millicores, "m")
    print("Recommended memory:", recommendation.memory_mib, "Mi")

    # 3. Cluster scaling and scheduling.
    node_capacity = ResourceVector(4000, 8192)
    node_allocatable = ResourceVector(3500, 7168)

    first_node = Node(
        "node-1",
        node_capacity,
        node_allocatable
    )

    cluster = KubernetesCluster()
    cluster.register_node(first_node)

    pending_pods = []

    for number in range(1, 17):
        pod = Pod(
            pod_id=f"application-{number}",
            resources=resources,
            actual_cpu_millicores=200,
            actual_memory_mib=300
        )

        if not cluster.deploy(pod):
            pending_pods.append(pod)

    print("\n3. CLUSTER AUTOSCALER")

    autoscaler = ClusterAutoscaler(
        minimum_nodes=1,
        maximum_nodes=5,
        nodes=[first_node]
    )

    added = autoscaler.scale_for_pending(pending_pods)

    print("Additional nodes:", added)
    print("Total nodes:", len(autoscaler.nodes))
    print("Remaining pending pods:", len(
        autoscaler.schedule_pods(
            [p for p in pending_pods if p.state != PodState.RUNNING]
        )
    ))

    # 4. Runtime limits.
    print("\n4. RESOURCE LIMIT ENFORCEMENT")

    memory_heavy_pod = Pod(
        "memory-intensive-job",
        ResourceConfiguration(
            requests=ResourceVector(500, 256),
            limits=ResourceVector(1000, 512)
        ),
        actual_cpu_millicores=700,
        actual_memory_mib=768
    )

    print(
        memory_heavy_pod.pod_id,
        "state:",
        memory_heavy_pod.evaluate_runtime().value
    )

    cluster.report()

    # 5. Edge cases.
    print("\n5. VALIDATION TESTS")

    try:
        HorizontalPodAutoscaler(5, 2, 60)
    except ValidationError as error:
        print("Invalid HPA configuration:", error)

    try:
        ResourceConfiguration(
            ResourceVector(2000, 1024),
            ResourceVector(1000, 512)
        ).validate()
    except ValidationError as error:
        print("Invalid resource configuration:", error)

    assert replicas == 5
    assert recommendation.cpu_millicores == 540
    assert recommendation.memory_mib == 840
    assert memory_heavy_pod.state == PodState.OOM_KILLED

    print("\nAll assertions passed.")


if __name__ == "__main__":
    demonstrate()
