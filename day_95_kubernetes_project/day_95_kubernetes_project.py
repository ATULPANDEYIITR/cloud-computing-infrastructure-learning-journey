#!/usr/bin/env python3
"""
Scalable Kubernetes Multi-Service Application
----------------------------------------------
Simulates and validates a production-oriented Kubernetes deployment
containing frontend, API, PostgreSQL, Redis, secrets, persistent storage,
horizontal scaling, services, and ingress.

Requires Python 3.10+.
Uses only the Python standard library.
"""

from __future__ import annotations

import json
import logging
import secrets as secure_random
import time
from dataclasses import asdict, dataclass, field
from enum import Enum
from typing import Any


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s | %(message)s"
)
logger = logging.getLogger("kubernetes-project")


class DeploymentError(Exception):
    """Raised when a deployment operation violates a cluster rule."""


class PodStatus(str, Enum):
    PENDING = "Pending"
    RUNNING = "Running"
    FAILED = "Failed"
    TERMINATED = "Terminated"


class ServiceType(str, Enum):
    CLUSTER_IP = "ClusterIP"
    NODE_PORT = "NodePort"
    LOAD_BALANCER = "LoadBalancer"


@dataclass
class ResourceRequirements:
    cpu_request_millicores: int
    memory_request_mb: int
    cpu_limit_millicores: int
    memory_limit_mb: int

    def validate(self) -> None:
        values = (
            self.cpu_request_millicores,
            self.memory_request_mb,
            self.cpu_limit_millicores,
            self.memory_limit_mb,
        )

        if any(value <= 0 for value in values):
            raise DeploymentError("Resource values must be positive.")

        if self.cpu_request_millicores > self.cpu_limit_millicores:
            raise DeploymentError("CPU request exceeds CPU limit.")

        if self.memory_request_mb > self.memory_limit_mb:
            raise DeploymentError("Memory request exceeds memory limit.")


@dataclass
class Container:
    name: str
    image: str
    port: int
    resources: ResourceRequirements
    environment: dict[str, str] = field(default_factory=dict)

    def validate(self) -> None:
        if not self.name or not self.image:
            raise DeploymentError("Container name and image are required.")

        if not 1 <= self.port <= 65535:
            raise DeploymentError("Invalid container port.")

        if self.image.endswith(":latest"):
            logger.warning(
                "%s uses latest. Production deployments should pin image versions.",
                self.name
            )

        self.resources.validate()


@dataclass
class Pod:
    name: str
    container: Container
    status: PodStatus = PodStatus.PENDING
    ready: bool = False
    restarts: int = 0
    cpu_usage_millicores: int = 0

    def start(self) -> None:
        self.container.validate()
        self.status = PodStatus.RUNNING
        self.ready = True

    def fail(self) -> None:
        self.status = PodStatus.FAILED
        self.ready = False
        self.restarts += 1

    def recover(self) -> None:
        if self.status != PodStatus.FAILED:
            raise DeploymentError("Only failed pods can recover.")

        self.status = PodStatus.RUNNING
        self.ready = True


@dataclass
class KubernetesService:
    name: str
    selector: str
    port: int
    target_port: int
    service_type: ServiceType = ServiceType.CLUSTER_IP

    def validate(self) -> None:
        if not self.name or not self.selector:
            raise DeploymentError("Service name and selector are required.")

        if not (1 <= self.port <= 65535):
            raise DeploymentError("Invalid service port.")

        if not (1 <= self.target_port <= 65535):
            raise DeploymentError("Invalid target port.")


@dataclass
class PersistentVolumeClaim:
    name: str
    storage_gb: int
    access_mode: str
    storage_class: str

    def validate(self) -> None:
        if self.storage_gb <= 0:
            raise DeploymentError("Storage must be positive.")

        if self.access_mode not in {"ReadWriteOnce", "ReadOnlyMany", "ReadWriteMany"}:
            raise DeploymentError("Unsupported storage access mode.")


@dataclass
class Secret:
    name: str
    values: dict[str, str]

    def validate(self) -> None:
        if not self.name or not self.values:
            raise DeploymentError("Secret must contain a name and values.")

        for key, value in self.values.items():
            if not key or not value:
                raise DeploymentError("Secret keys and values cannot be empty.")

    def masked(self) -> dict[str, str]:
        return {key: "********" for key in self.values}


@dataclass
class IngressRule:
    hostname: str
    path: str
    service_name: str
    service_port: int

    def validate(self) -> None:
        if not self.hostname or not self.service_name:
            raise DeploymentError("Ingress hostname and service are required.")

        if not self.path.startswith("/"):
            raise DeploymentError("Ingress paths must start with /")


@dataclass
class HorizontalPodAutoscaler:
    name: str
    deployment_name: str
    min_replicas: int
    max_replicas: int
    target_cpu_percent: int

    def validate(self) -> None:
        if self.min_replicas < 1:
            raise DeploymentError("Minimum replicas must be at least one.")

        if self.max_replicas < self.min_replicas:
            raise DeploymentError("Maximum replicas cannot be below minimum.")

        if not 1 <= self.target_cpu_percent <= 100:
            raise DeploymentError("CPU target must be between 1 and 100.")

    def calculate_replicas(
        self,
        current_replicas: int,
        average_cpu_percent: float
    ) -> int:
        self.validate()

        if current_replicas < 1 or average_cpu_percent < 0:
            raise DeploymentError("Invalid autoscaling input.")

        # Kubernetes HPA uses a utilization ratio and rounds up.
        desired = int(
            current_replicas * average_cpu_percent / self.target_cpu_percent
            + 0.999999
        )

        return max(
            self.min_replicas,
            min(self.max_replicas, desired)
        )


class KubernetesCluster:
    def __init__(self, namespace: str, node_count: int):
        if not namespace:
            raise DeploymentError("Namespace cannot be empty.")

        if node_count < 1:
            raise DeploymentError("Cluster requires at least one node.")

        self.namespace = namespace
        self.node_count = node_count
        self.deployments: dict[str, list[Pod]] = {}
        self.services: dict[str, KubernetesService] = {}
        self.storage: dict[str, PersistentVolumeClaim] = {}
        self.secrets: dict[str, Secret] = {}
        self.ingress_rules: list[IngressRule] = []
        self.scalers: dict[str, HorizontalPodAutoscaler] = {}

    def deploy(
        self,
        name: str,
        container: Container,
        replicas: int
    ) -> None:
        if not name or replicas < 1:
            raise DeploymentError("Invalid deployment configuration.")

        if name in self.deployments:
            raise DeploymentError(f"Deployment {name} already exists.")

        container.validate()

        pods = [
            Pod(
                name=f"{name}-{index + 1}",
                container=container
            )
            for index in range(replicas)
        ]

        for pod in pods:
            pod.start()

        self.deployments[name] = pods

        logger.info(
            "Deployment %s started with %d replicas.",
            name,
            replicas
        )

    def add_service(self, service: KubernetesService) -> None:
        service.validate()

        if service.name in self.services:
            raise DeploymentError("Service already exists.")

        if service.selector not in self.deployments:
            raise DeploymentError("Service selector has no matching deployment.")

        self.services[service.name] = service

    def add_storage(self, claim: PersistentVolumeClaim) -> None:
        claim.validate()

        if claim.name in self.storage:
            raise DeploymentError("Storage claim already exists.")

        self.storage[claim.name] = claim

    def add_secret(self, secret: Secret) -> None:
        secret.validate()

        if secret.name in self.secrets:
            raise DeploymentError("Secret already exists.")

        self.secrets[secret.name] = secret

    def add_ingress(self, rule: IngressRule) -> None:
        rule.validate()

        if rule.service_name not in self.services:
            raise DeploymentError("Ingress references an unknown service.")

        service = self.services[rule.service_name]

        if rule.service_port != service.port:
            raise DeploymentError("Ingress service port does not match.")

        if any(
            existing.hostname == rule.hostname
            and existing.path == rule.path
            for existing in self.ingress_rules
        ):
            raise DeploymentError("Duplicate ingress hostname and path.")

        self.ingress_rules.append(rule)

    def add_autoscaler(self, scaler: HorizontalPodAutoscaler) -> None:
        scaler.validate()

        if scaler.deployment_name not in self.deployments:
            raise DeploymentError("Unknown deployment for autoscaling.")

        self.scalers[scaler.name] = scaler

    def scale(self, deployment_name: str, replicas: int) -> None:
        if deployment_name not in self.deployments:
            raise DeploymentError("Unknown deployment.")

        if replicas < 1:
            raise DeploymentError("A deployment must retain at least one replica.")

        pods = self.deployments[deployment_name]
        container = pods[0].container

        if replicas > len(pods):
            for index in range(len(pods), replicas):
                pod = Pod(f"{deployment_name}-{index + 1}", container)
                pod.start()
                pods.append(pod)

        elif replicas < len(pods):
            del pods[replicas:]

        logger.info(
            "Scaled %s to %d replicas.",
            deployment_name,
            replicas
        )

    def autoscale(
        self,
        scaler_name: str,
        average_cpu_percent: float
    ) -> int:
        if scaler_name not in self.scalers:
            raise DeploymentError("Unknown autoscaler.")

        scaler = self.scalers[scaler_name]
        current = len(self.deployments[scaler.deployment_name])

        desired = scaler.calculate_replicas(
            current,
            average_cpu_percent
        )

        self.scale(scaler.deployment_name, desired)
        return desired

    def simulate_failure(self, deployment_name: str, pod_index: int) -> None:
        pods = self.deployments.get(deployment_name)

        if pods is None or not 0 <= pod_index < len(pods):
            raise DeploymentError("Invalid deployment or pod index.")

        pods[pod_index].fail()

    def reconcile(self, deployment_name: str) -> None:
        """Simulate a controller restoring the desired replica count."""
        pods = self.deployments[deployment_name]
        container = pods[0].container

        for index, pod in enumerate(pods):
            if pod.status == PodStatus.FAILED:
                replacement = Pod(
                    name=f"{deployment_name}-{index + 1}",
                    container=container
                )
                replacement.start()
                pods[index] = replacement

    def service_endpoints(self, service_name: str) -> list[str]:
        service = self.services[service_name]

        return [
            pod.name
            for pod in self.deployments[service.selector]
            if pod.ready and pod.status == PodStatus.RUNNING
        ]

    def health_report(self) -> dict[str, Any]:
        report = {}

        for name, pods in self.deployments.items():
            report[name] = {
                "desired_replicas": len(pods),
                "ready_replicas": sum(pod.ready for pod in pods),
                "failed_replicas": sum(
                    pod.status == PodStatus.FAILED for pod in pods
                ),
                "restarts": sum(pod.restarts for pod in pods),
            }

        return report

    def validate_cluster(self) -> None:
        for service in self.services.values():
            service.validate()

        for rule in self.ingress_rules:
            rule.validate()

        for claim in self.storage.values():
            claim.validate()

        for secret in self.secrets.values():
            secret.validate()


def create_container(
    name: str,
    image: str,
    port: int,
    cpu: int,
    memory: int
) -> Container:
    return Container(
        name=name,
        image=image,
        port=port,
        resources=ResourceRequirements(
            cpu_request_millicores=cpu,
            memory_request_mb=memory,
            cpu_limit_millicores=cpu * 2,
            memory_limit_mb=memory * 2,
        ),
    )


def run_demo() -> None:
    cluster = KubernetesCluster(
        namespace="production",
        node_count=3
    )

    # Application workloads.
    frontend = create_container(
        "frontend",
        "nginx:1.27",
        80,
        100,
        128
    )

    api = create_container(
        "api",
        "python:3.13-slim",
        8000,
        250,
        256
    )

    database = create_container(
        "postgres",
        "postgres:17",
        5432,
        500,
        1024
    )

    cache = create_container(
        "redis",
        "redis:7.4",
        6379,
        100,
        128
    )

    cluster.deploy("frontend", frontend, 2)
    cluster.deploy("api", api, 3)
    cluster.deploy("database", database, 1)
    cluster.deploy("cache", cache, 1)

    # Internal service discovery.
    cluster.add_service(
        KubernetesService(
            "frontend-service",
            "frontend",
            80,
            80
        )
    )

    cluster.add_service(
        KubernetesService(
            "api-service",
            "api",
            8000,
            8000
        )
    )

    cluster.add_service(
        KubernetesService(
            "database-service",
            "database",
            5432,
            5432
        )
    )

    cluster.add_service(
        KubernetesService(
            "cache-service",
            "cache",
            6379,
            6379
        )
    )

    # Persistent database storage.
    cluster.add_storage(
        PersistentVolumeClaim(
            "postgres-data",
            20,
            "ReadWriteOnce",
            "standard"
        )
    )

    # Example secret. Real applications should load credentials from
    # an external secret manager or securely provisioned Kubernetes Secret.
    cluster.add_secret(
        Secret(
            "database-credentials",
            {
                "username": "application_user",
                "password": secure_random.token_urlsafe(24),
            }
        )
    )

    # External HTTP routing.
    cluster.add_ingress(
        IngressRule(
            "app.example.com",
            "/",
            "frontend-service",
            80
        )
    )

    cluster.add_ingress(
        IngressRule(
            "app.example.com",
            "/api",
            "api-service",
            8000
        )
    )

    # Horizontal scaling.
    cluster.add_autoscaler(
        HorizontalPodAutoscaler(
            "api-hpa",
            "api",
            min_replicas=2,
            max_replicas=10,
            target_cpu_percent=70
        )
    )

    print("\nINITIAL CLUSTER HEALTH")
    print(json.dumps(cluster.health_report(), indent=2))

    print("\nAPI SERVICE ENDPOINTS")
    print(cluster.service_endpoints("api-service"))

    print("\nAUTOSCALING")
    desired = cluster.autoscale("api-hpa", 140)
    print(f"Desired API replicas: {desired}")

    # Failure and reconciliation.
    print("\nFAILURE RECOVERY")
    cluster.simulate_failure("api", 0)
    print("Before reconciliation:")
    print(json.dumps(cluster.health_report(), indent=2))

    cluster.reconcile("api")
    print("After reconciliation:")
    print(json.dumps(cluster.health_report(), indent=2))

    # Verify secret masking.
    print("\nSECRET INSPECTION")
    print(cluster.secrets["database-credentials"].masked())

    # Final validation.
    cluster.validate_cluster()

    print("\nINGRESS RULES")
    print(json.dumps(
        [asdict(rule) for rule in cluster.ingress_rules],
        indent=2
    ))

    print("\nDEPLOYMENT COMPLETED SUCCESSFULLY")


if __name__ == "__main__":
    try:
        run_demo()
    except (DeploymentError, KeyError, ValueError) as error:
        logger.error("Deployment failed: %s", error)
        raise SystemExit(1)
