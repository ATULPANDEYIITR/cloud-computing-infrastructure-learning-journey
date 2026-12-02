#!/usr/bin/env python3
"""
Kubernetes Networking Simulation
=================================
Models:
- Container Network Interface (CNI)
- Pod IP allocation and connectivity
- Pod-to-pod networking
- Kubernetes Services and endpoint selection
- NetworkPolicy ingress and egress enforcement
- Ingress routing
- DNS-style service discovery
- Network troubleshooting and validation

Python 3.10+
Standard library only.
"""

from __future__ import annotations

import ipaddress
import json
import logging
import random
from dataclasses import dataclass, field
from enum import Enum
from typing import Optional


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)

logger = logging.getLogger("kubernetes-networking")


# ============================================================
# ENUMERATIONS
# ============================================================

class PodStatus(Enum):
    PENDING = "Pending"
    RUNNING = "Running"
    FAILED = "Failed"


class Protocol(Enum):
    TCP = "TCP"
    UDP = "UDP"


class TrafficDirection(Enum):
    INGRESS = "Ingress"
    EGRESS = "Egress"


class PolicyAction(Enum):
    ALLOW = "Allow"
    DENY = "Deny"


# ============================================================
# EXCEPTIONS
# ============================================================

class NetworkingError(Exception):
    """Base networking exception."""


class IPAllocationError(NetworkingError):
    pass


class DuplicateResourceError(NetworkingError):
    pass


class ResourceNotFoundError(NetworkingError):
    pass


class PolicyValidationError(NetworkingError):
    pass


# ============================================================
# DOMAIN MODELS
# ============================================================

@dataclass
class Pod:
    name: str
    namespace: str
    labels: dict[str, str]
    node: str
    ip_address: Optional[str] = None
    status: PodStatus = PodStatus.PENDING
    ports: dict[int, Protocol] = field(default_factory=dict)

    def __post_init__(self):
        if not self.name or not self.namespace:
            raise ValueError("Pod name and namespace are required.")

        if not self.node:
            raise ValueError("Node name is required.")

        if not isinstance(self.labels, dict):
            raise ValueError("Pod labels must be a dictionary.")

        for port, protocol in self.ports.items():
            if not 1 <= port <= 65535:
                raise ValueError(f"Invalid container port: {port}")

            if not isinstance(protocol, Protocol):
                raise ValueError("Invalid port protocol.")


@dataclass
class NetworkRule:
    direction: TrafficDirection
    action: PolicyAction
    peer_labels: dict[str, str] = field(default_factory=dict)
    peer_namespace: Optional[str] = None
    ports: set[int] = field(default_factory=set)
    protocol: Protocol = Protocol.TCP

    def matches(self, source: Pod, destination: Pod, port: int) -> bool:
        peer = destination if self.direction == TrafficDirection.INGRESS else source

        if self.peer_namespace and peer.namespace != self.peer_namespace:
            return False

        if any(
            peer.labels.get(key) != value
            for key, value in self.peer_labels.items()
        ):
            return False

        if self.ports and port not in self.ports:
            return False

        return True


@dataclass
class NetworkPolicy:
    name: str
    namespace: str
    pod_selector: dict[str, str]
    rules: list[NetworkRule]
    policy_types: set[TrafficDirection]

    def selects(self, pod: Pod) -> bool:
        return (
            pod.namespace == self.namespace
            and all(
                pod.labels.get(key) == value
                for key, value in self.pod_selector.items()
            )
        )


@dataclass
class Service:
    name: str
    namespace: str
    selector: dict[str, str]
    port: int
    target_port: int
    protocol: Protocol = Protocol.TCP
    cluster_ip: Optional[str] = None

    def __post_init__(self):
        if not self.name or not self.namespace:
            raise ValueError("Service name and namespace are required.")

        if not 1 <= self.port <= 65535:
            raise ValueError("Invalid service port.")

        if not 1 <= self.target_port <= 65535:
            raise ValueError("Invalid target port.")


@dataclass
class IngressRule:
    host: str
    path: str
    service_name: str
    service_port: int


# ============================================================
# CNI NETWORK
# ============================================================

class CNINetwork:
    """
    Simplified CNI implementation.

    The model allocates unique IP addresses from a Pod CIDR.
    It does not implement actual Linux network namespaces,
    veth pairs, routing tables, or packet forwarding.
    """

    def __init__(self, pod_cidr: str):
        self.network = ipaddress.ip_network(pod_cidr, strict=True)
        self.allocated: set[str] = set()
        self.cursor = 0
        self.hosts = list(self.network.hosts())

        if not self.hosts:
            raise IPAllocationError("Pod CIDR has no usable addresses.")

    def allocate(self) -> str:
        if len(self.allocated) >= len(self.hosts):
            raise IPAllocationError("Pod CIDR address pool exhausted.")

        while self.cursor < len(self.hosts):
            address = str(self.hosts[self.cursor])
            self.cursor += 1

            if address not in self.allocated:
                self.allocated.add(address)
                return address

        raise IPAllocationError("No available Pod IP addresses.")

    def release(self, address: str) -> None:
        if address not in self.allocated:
            raise ResourceNotFoundError(f"IP not allocated: {address}")

        self.allocated.remove(address)

    def contains(self, address: str) -> bool:
        return ipaddress.ip_address(address) in self.network


# ============================================================
# CLUSTER
# ============================================================

class KubernetesCluster:

    def __init__(self, pod_cidr: str, service_cidr: str):
        self.cni = CNINetwork(pod_cidr)
        self.service_network = ipaddress.ip_network(
            service_cidr,
            strict=True
        )

        self.service_hosts = iter(self.service_network.hosts())

        self.pods: dict[tuple[str, str], Pod] = {}
        self.services: dict[tuple[str, str], Service] = {}
        self.policies: list[NetworkPolicy] = []
        self.ingress_rules: list[IngressRule] = []

        self.network_events: list[dict] = []

    def record(self, event: str, details: dict) -> None:
        self.network_events.append({
            "event": event,
            "details": details
        })

    def create_pod(self, pod: Pod) -> Pod:
        key = (pod.namespace, pod.name)

        if key in self.pods:
            raise DuplicateResourceError(f"Pod already exists: {key}")

        address = self.cni.allocate()

        pod.ip_address = address
        pod.status = PodStatus.RUNNING

        self.pods[key] = pod

        self.record("POD_CREATED", {
            "pod": pod.name,
            "namespace": pod.namespace,
            "ip": address,
            "node": pod.node
        })

        return pod

    def delete_pod(self, namespace: str, name: str) -> None:
        key = (namespace, name)

        pod = self.pods.pop(key, None)

        if pod is None:
            raise ResourceNotFoundError(f"Pod not found: {key}")

        if pod.ip_address:
            self.cni.release(pod.ip_address)

        self.record("POD_DELETED", {"pod": name})

    def add_policy(self, policy: NetworkPolicy) -> None:
        if not policy.name or not policy.namespace:
            raise PolicyValidationError("Invalid policy identity.")

        if not policy.policy_types:
            raise PolicyValidationError("Policy types cannot be empty.")

        if any(
            existing.name == policy.name
            and existing.namespace == policy.namespace
            for existing in self.policies
        ):
            raise DuplicateResourceError("Duplicate NetworkPolicy.")

        self.policies.append(policy)

        self.record("NETWORK_POLICY_CREATED", {
            "name": policy.name,
            "namespace": policy.namespace
        })

    def add_service(self, service: Service) -> Service:
        key = (service.namespace, service.name)

        if key in self.services:
            raise DuplicateResourceError("Service already exists.")

        try:
            service_ip = str(next(self.service_hosts))
        except StopIteration as exc:
            raise NetworkingError(
                "Service CIDR address pool exhausted."
            ) from exc

        service.cluster_ip = service_ip
        self.services[key] = service

        self.record("SERVICE_CREATED", {
            "service": service.name,
            "cluster_ip": service_ip,
            "port": service.port
        })

        return service

    def add_ingress(self, rule: IngressRule) -> None:
        if not rule.host or not rule.path.startswith("/"):
            raise ValueError("Invalid ingress host or path.")

        if rule.service_port not in range(1, 65536):
            raise ValueError("Invalid ingress service port.")

        self.ingress_rules.append(rule)

    def get_pod(self, namespace: str, name: str) -> Pod:
        pod = self.pods.get((namespace, name))

        if pod is None:
            raise ResourceNotFoundError(
                f"Pod {namespace}/{name} not found."
            )

        return pod

    def get_service_endpoints(self, service: Service) -> list[Pod]:
        return [
            pod
            for pod in self.pods.values()
            if pod.namespace == service.namespace
            and pod.status == PodStatus.RUNNING
            and all(
                pod.labels.get(key) == value
                for key, value in service.selector.items()
            )
            and service.target_port in pod.ports
            and pod.ports[service.target_port] == service.protocol
        ]

    # --------------------------------------------------------
    # NETWORK POLICY EVALUATION
    # --------------------------------------------------------

    def is_allowed(
        self,
        source: Pod,
        destination: Pod,
        port: int,
        protocol: Protocol = Protocol.TCP
    ) -> bool:

        if not 1 <= port <= 65535:
            raise ValueError("Invalid destination port.")

        if source.status != PodStatus.RUNNING:
            return False

        if destination.status != PodStatus.RUNNING:
            return False

        if not destination.ip_address or not source.ip_address:
            return False

        if not self.cni.contains(source.ip_address):
            return False

        if not self.cni.contains(destination.ip_address):
            return False

        if source.namespace == destination.namespace:
            if source.ip_address == destination.ip_address:
                return True

        # Kubernetes NetworkPolicy enforcement is additive:
        # a matching allow rule in any selecting policy permits
        # the corresponding traffic direction.
        #
        # Ingress and egress isolation are evaluated independently.

        for direction, peer_source, peer_destination in (
            (
                TrafficDirection.EGRESS,
                source,
                destination
            ),
            (
                TrafficDirection.INGRESS,
                source,
                destination
            )
        ):
            relevant = [
                policy
                for policy in self.policies
                if direction in policy.policy_types
                and policy.selects(
                    source if direction == TrafficDirection.EGRESS
                    else destination
                )
            ]

            if not relevant:
                continue

            allowed = False

            for policy in relevant:
                for rule in policy.rules:
                    if rule.direction != direction:
                        continue

                    if rule.protocol != protocol:
                        continue

                    if rule.matches(
                        peer_source,
                        peer_destination,
                        port
                    ):
                        if rule.action == PolicyAction.ALLOW:
                            allowed = True

            if not allowed:
                return False

        return True

    # --------------------------------------------------------
    # POD-TO-POD COMMUNICATION
    # --------------------------------------------------------

    def communicate(
        self,
        source_namespace: str,
        source_name: str,
        destination_namespace: str,
        destination_name: str,
        port: int,
        protocol: Protocol = Protocol.TCP
    ) -> bool:

        source = self.get_pod(source_namespace, source_name)

        destination = self.get_pod(
            destination_namespace,
            destination_name
        )

        allowed = self.is_allowed(
            source,
            destination,
            port,
            protocol
        )

        self.record(
            "CONNECTION_ALLOWED" if allowed else "CONNECTION_DENIED",
            {
                "source": source.name,
                "destination": destination.name,
                "port": port,
                "protocol": protocol.value
            }
        )

        return allowed

    # --------------------------------------------------------
    # SERVICE COMMUNICATION
    # --------------------------------------------------------

    def access_service(
        self,
        namespace: str,
        service_name: str,
        source_namespace: str,
        source_name: str
    ) -> Optional[Pod]:

        service = self.services.get((namespace, service_name))

        if service is None:
            raise ResourceNotFoundError("Service not found.")

        source = self.get_pod(source_namespace, source_name)

        endpoints = self.get_service_endpoints(service)

        if not endpoints:
            logger.warning("Service has no ready endpoints.")
            return None

        # Deterministic round-robin is represented by selection
        # using a random choice in this standalone simulation.
        random.seed(f"{source.name}:{service.name}:{len(self.network_events)}")
        candidates = endpoints.copy()

        random.shuffle(candidates)

        for endpoint in candidates:
            if self.is_allowed(
                source,
                endpoint,
                service.target_port,
                service.protocol
            ):
                self.record("SERVICE_CONNECTION", {
                    "service": service.name,
                    "endpoint": endpoint.name,
                    "cluster_ip": service.cluster_ip
                })

                return endpoint

        self.record("SERVICE_CONNECTION_DENIED", {
            "service": service.name,
            "source": source.name
        })

        return None

    def resolve_service(self, namespace: str, service_name: str) -> str:
        service = self.services.get((namespace, service_name))

        if service is None:
            raise ResourceNotFoundError("DNS name does not resolve.")

        return (
            f"{service.name}.{service.namespace}.svc.cluster.local"
        )

    # --------------------------------------------------------
    # INGRESS ROUTING
    # --------------------------------------------------------

    def route_ingress(
        self,
        host: str,
        path: str,
        source_namespace: str,
        source_name: str
    ) -> Optional[Pod]:

        matches = [
            rule
            for rule in self.ingress_rules
            if rule.host == host
            and path.startswith(rule.path)
        ]

        if not matches:
            logger.warning("No matching ingress rule.")
            return None

        # Prefer the longest matching path.
        rule = max(matches, key=lambda item: len(item.path))

        service = self.services.get(
            (source_namespace, rule.service_name)
        )

        if service is None or service.port != rule.service_port:
            logger.warning("Ingress backend service is unavailable.")
            return None

        return self.access_service(
            source_namespace,
            rule.service_name,
            source_namespace,
            source_name
        )

    # --------------------------------------------------------
    # TROUBLESHOOTING
    # --------------------------------------------------------

    def diagnose(self) -> dict:
        return {
            "pod_count": len(self.pods),
            "service_count": len(self.services),
            "policy_count": len(self.policies),
            "running_pods": sum(
                pod.status == PodStatus.RUNNING
                for pod in self.pods.values()
            ),
            "unassigned_pods": sum(
                pod.ip_address is None
                for pod in self.pods.values()
            ),
            "services_without_endpoints": [
                service.name
                for service in self.services.values()
                if not self.get_service_endpoints(service)
            ],
            "allocated_ips": len(self.cni.allocated),
            "events": len(self.network_events)
        }

    def export_events(self, filename: str) -> None:
        with open(filename, "w", encoding="utf-8") as file:
            json.dump(
                self.network_events,
                file,
                indent=2
            )


# ============================================================
# EXECUTABLE SCENARIO
# ============================================================

def main() -> None:

    cluster = KubernetesCluster(
        pod_cidr="10.244.0.0/24",
        service_cidr="10.96.0.0/24"
    )

    frontend = cluster.create_pod(
        Pod(
            name="frontend-01",
            namespace="production",
            labels={"app": "frontend", "tier": "web"},
            node="worker-01",
            ports={8080: Protocol.TCP}
        )
    )

    backend = cluster.create_pod(
        Pod(
            name="backend-01",
            namespace="production",
            labels={"app": "backend", "tier": "application"},
            node="worker-02",
            ports={8080: Protocol.TCP}
        )
    )

    database = cluster.create_pod(
        Pod(
            name="database-01",
            namespace="production",
            labels={"app": "database", "tier": "data"},
            node="worker-03",
            ports={5432: Protocol.TCP}
        )
    )

    monitoring = cluster.create_pod(
        Pod(
            name="monitoring-01",
            namespace="monitoring",
            labels={"app": "monitoring"},
            node="worker-01",
            ports={9090: Protocol.TCP}
        )
    )

    # Backend accepts traffic from frontend on TCP 8080.
    cluster.add_policy(
        NetworkPolicy(
            name="backend-ingress",
            namespace="production",
            pod_selector={"app": "backend"},
            policy_types={TrafficDirection.INGRESS},
            rules=[
                NetworkRule(
                    direction=TrafficDirection.INGRESS,
                    action=PolicyAction.ALLOW,
                    peer_labels={"app": "frontend"},
                    peer_namespace="production",
                    ports={8080}
                )
            ]
        )
    )

    # Database accepts traffic from backend on TCP 5432.
    cluster.add_policy(
        NetworkPolicy(
            name="database-ingress",
            namespace="production",
            pod_selector={"app": "database"},
            policy_types={TrafficDirection.INGRESS},
            rules=[
                NetworkRule(
                    direction=TrafficDirection.INGRESS,
                    action=PolicyAction.ALLOW,
                    peer_labels={"app": "backend"},
                    peer_namespace="production",
                    ports={5432}
                )
            ]
        )
    )

    # Create backend Service.
    backend_service = cluster.add_service(
        Service(
            name="backend-service",
            namespace="production",
            selector={"app": "backend"},
            port=80,
            target_port=8080
        )
    )

    # Create database Service.
    cluster.add_service(
        Service(
            name="database-service",
            namespace="production",
            selector={"app": "database"},
            port=5432,
            target_port=5432
        )
    )

    # Configure HTTP ingress.
    cluster.add_ingress(
        IngressRule(
            host="application.example.com",
            path="/api",
            service_name="backend-service",
            service_port=80
        )
    )

    print("\n=== POD NETWORKING ===")

    print(
        "Frontend to backend:",
        cluster.communicate(
            "production", "frontend-01",
            "production", "backend-01",
            8080
        )
    )

    print(
        "Frontend to database:",
        cluster.communicate(
            "production", "frontend-01",
            "production", "database-01",
            5432
        )
    )

    print(
        "Backend to database:",
        cluster.communicate(
            "production", "backend-01",
            "production", "database-01",
            5432
        )
    )

    print("\n=== SERVICE DISCOVERY ===")

    print(cluster.resolve_service(
        "production",
        "backend-service"
    ))

    endpoint = cluster.access_service(
        "production",
        "backend-service",
        "production",
        "frontend-01"
    )

    print(
        "Selected endpoint:",
        endpoint.name if endpoint else "Unavailable"
    )

    print("\n=== INGRESS ===")

    ingress_endpoint = cluster.route_ingress(
        "application.example.com",
        "/api/users",
        "production",
        "frontend-01"
    )

    print(
        "Ingress destination:",
        ingress_endpoint.name if ingress_endpoint else "Unavailable"
    )

    print("\n=== TROUBLESHOOTING ===")

    print(json.dumps(cluster.diagnose(), indent=2))

    # Validate expected behavior.
    assert cluster.is_allowed(frontend, backend, 8080)
    assert not cluster.is_allowed(frontend, database, 5432)
    assert cluster.is_allowed(backend, database, 5432)
    assert endpoint is not None
    assert ingress_endpoint is not None

    print("\nAll networking assertions passed.")


if __name__ == "__main__":
    main()
