#!/usr/bin/env python3
"""
Kubernetes Services: ClusterIP, NodePort, LoadBalancer, Service Discovery and DNS.

A self-contained Kubernetes Service networking simulator.
Python 3.10+ | Standard library only.
"""

from __future__ import annotations

import ipaddress
import json
import logging
import random
import re
from dataclasses import asdict, dataclass, field
from enum import Enum
from typing import Optional


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)
logger = logging.getLogger("kubernetes-services")


class ServiceType(str, Enum):
    CLUSTER_IP = "ClusterIP"
    NODE_PORT = "NodePort"
    LOAD_BALANCER = "LoadBalancer"


class Protocol(str, Enum):
    TCP = "TCP"
    UDP = "UDP"


class ServiceStatus(str, Enum):
    PENDING = "Pending"
    ACTIVE = "Active"
    FAILED = "Failed"


class KubernetesError(Exception):
    """Base exception for simulated Kubernetes networking."""


class ValidationError(KubernetesError):
    pass


class ServiceNotFoundError(KubernetesError):
    pass


class NoHealthyEndpointError(KubernetesError):
    pass


class PortConflictError(KubernetesError):
    pass


def validate_name(name: str) -> None:
    pattern = r"^[a-z0-9]([-a-z0-9]*[a-z0-9])?$"
    if not isinstance(name, str) or not re.fullmatch(pattern, name):
        raise ValidationError(f"Invalid Kubernetes resource name: {name!r}")


def validate_port(port: int, field_name: str = "port") -> None:
    if isinstance(port, bool) or not isinstance(port, int):
        raise ValidationError(f"{field_name} must be an integer")
    if not 1 <= port <= 65535:
        raise ValidationError(f"{field_name} must be between 1 and 65535")


@dataclass
class Pod:
    name: str
    namespace: str
    labels: dict[str, str]
    ip: str
    ports: dict[str, int]
    ready: bool = True

    def __post_init__(self):
        validate_name(self.name)
        validate_name(self.namespace)
        try:
            address = ipaddress.ip_address(self.ip)
            if not address.is_private:
                raise ValidationError("Pod IP must be a private address")
        except ValueError as exc:
            raise ValidationError("Invalid Pod IP") from exc

        for name, port in self.ports.items():
            validate_name(name)
            validate_port(port)


@dataclass
class ServicePort:
    name: str
    port: int
    target_port: int
    protocol: Protocol = Protocol.TCP
    node_port: Optional[int] = None

    def __post_init__(self):
        validate_name(self.name)
        validate_port(self.port, "service port")
        validate_port(self.target_port, "target port")
        if self.node_port is not None:
            validate_port(self.node_port, "node port")
            if not 30000 <= self.node_port <= 32767:
                raise ValidationError("NodePort must be in range 30000-32767")


@dataclass
class Service:
    name: str
    namespace: str
    selector: dict[str, str]
    service_type: ServiceType
    ports: list[ServicePort]
    cluster_ip: Optional[str] = None
    external_ip: Optional[str] = None
    status: ServiceStatus = ServiceStatus.PENDING
    endpoints: list[str] = field(default_factory=list)

    @property
    def dns_name(self) -> str:
        return f"{self.name}.{self.namespace}.svc.cluster.local"


class IPAllocator:
    """Allocate unique addresses from a configurable private subnet."""

    def __init__(self, network: str):
        self.network = ipaddress.ip_network(network)
        self.available = iter(self.network.hosts())
        self.allocated: set[str] = set()

    def allocate(self) -> str:
        for address in self.available:
            value = str(address)
            if value not in self.allocated:
                self.allocated.add(value)
                return value
        raise KubernetesError("IP address pool exhausted")

    def release(self, address: str) -> None:
        self.allocated.discard(address)


class DNSRegistry:
    """Simulates Kubernetes Service DNS registration and resolution."""

    def __init__(self):
        self.records: dict[str, str] = {}

    def register(self, service: Service) -> None:
        if service.cluster_ip:
            self.records[service.dns_name] = service.cluster_ip
            self.records[
                f"{service.name}.{service.namespace}"
            ] = service.cluster_ip

    def unregister(self, service: Service) -> None:
        self.records.pop(service.dns_name, None)
        self.records.pop(
            f"{service.name}.{service.namespace}", None
        )

    def resolve(self, hostname: str) -> str:
        try:
            return self.records[hostname]
        except KeyError as exc:
            raise ServiceNotFoundError(
                f"DNS record not found: {hostname}"
            ) from exc


class KubernetesCluster:
    """
    Models Service creation, selector matching, endpoint updates,
    DNS, NodePort forwarding and external LoadBalancer access.
    """

    def __init__(self):
        self.pods: dict[str, Pod] = {}
        self.services: dict[str, Service] = {}
        self.nodes = {
            "worker-1": "192.168.1.10",
            "worker-2": "192.168.1.11",
        }

        self.cluster_allocator = IPAllocator("10.96.0.0/24")
        self.external_allocator = IPAllocator("203.0.113.0/28")
        self.dns = DNSRegistry()
        self.node_ports: dict[int, str] = {}

    @staticmethod
    def resource_key(name: str, namespace: str) -> str:
        return f"{namespace}/{name}"

    def add_pod(self, pod: Pod) -> None:
        key = self.resource_key(pod.name, pod.namespace)
        if key in self.pods:
            raise ValidationError(f"Pod already exists: {key}")

        for existing in self.pods.values():
            if existing.ip == pod.ip:
                raise ValidationError(f"Duplicate Pod IP: {pod.ip}")

        self.pods[key] = pod
        self.reconcile_services(pod.namespace)

    def remove_pod(self, name: str, namespace: str) -> None:
        key = self.resource_key(name, namespace)
        if key not in self.pods:
            raise KubernetesError(f"Pod not found: {key}")

        del self.pods[key]
        self.reconcile_services(namespace)

    def set_pod_readiness(
        self, name: str, namespace: str, ready: bool
    ) -> None:
        key = self.resource_key(name, namespace)
        if key not in self.pods:
            raise KubernetesError(f"Pod not found: {key}")

        self.pods[key].ready = ready
        self.reconcile_services(namespace)

    def create_service(self, service: Service) -> Service:
        key = self.resource_key(service.name, service.namespace)

        if key in self.services:
            raise ValidationError(f"Service already exists: {key}")

        if not service.selector:
            raise ValidationError("Selector cannot be empty")

        if not service.ports:
            raise ValidationError("At least one Service port is required")

        port_names = [port.name for port in service.ports]
        if len(port_names) != len(set(port_names)):
            raise ValidationError("Service port names must be unique")

        if service.service_type == ServiceType.CLUSTER_IP:
            if any(p.node_port is not None for p in service.ports):
                raise ValidationError(
                    "ClusterIP Services cannot declare NodePorts"
                )

        if service.service_type == ServiceType.NODE_PORT:
            for port in service.ports:
                if port.node_port is None:
                    raise ValidationError(
                        "NodePort Service requires node_port"
                    )

        if service.service_type == ServiceType.LOAD_BALANCER:
            for port in service.ports:
                if port.node_port is None:
                    raise ValidationError(
                        "This simulator requires a NodePort "
                        "for LoadBalancer backend forwarding"
                    )

        reserved = []
        try:
            for port in service.ports:
                if port.node_port is not None:
                    if port.node_port in self.node_ports:
                        raise PortConflictError(
                            f"NodePort already allocated: {port.node_port}"
                        )
                    self.node_ports[port.node_port] = key
                    reserved.append(port.node_port)

            service.cluster_ip = self.cluster_allocator.allocate()

            if service.service_type == ServiceType.LOAD_BALANCER:
                service.external_ip = self.external_allocator.allocate()

            self.services[key] = service
            self.reconcile_service(service)
            self.dns.register(service)

            return service

        except Exception:
            for port in reserved:
                self.node_ports.pop(port, None)

            if service.cluster_ip:
                self.cluster_allocator.release(service.cluster_ip)
                service.cluster_ip = None

            if service.external_ip:
                self.external_allocator.release(service.external_ip)
                service.external_ip = None

            raise

    def reconcile_services(self, namespace: str) -> None:
        for service in self.services.values():
            if service.namespace == namespace:
                self.reconcile_service(service)

    def reconcile_service(self, service: Service) -> None:
        """
        Endpoint selection is based on namespace and label equality.
        Unready Pods are excluded from normal Service endpoints.
        """

        service.endpoints = [
            pod.ip
            for pod in self.pods.values()
            if pod.namespace == service.namespace
            and pod.ready
            and all(
                pod.labels.get(key) == value
                for key, value in service.selector.items()
            )
        ]

        service.status = (
            ServiceStatus.ACTIVE
            if service.endpoints
            else ServiceStatus.PENDING
        )

    def get_service(
        self, name: str, namespace: str
    ) -> Service:
        key = self.resource_key(name, namespace)
        try:
            return self.services[key]
        except KeyError as exc:
            raise ServiceNotFoundError(key) from exc

    def select_endpoint(self, service: Service) -> Pod:
        healthy = [
            pod for pod in self.pods.values()
            if pod.ip in service.endpoints
        ]

        if not healthy:
            raise NoHealthyEndpointError(
                f"No ready endpoints for {service.dns_name}"
            )

        # Round-robin state can replace random selection in production.
        return random.choice(healthy)

    def connect(
        self,
        service_name: str,
        namespace: str,
        service_port: int
    ) -> dict:
        service = self.get_service(service_name, namespace)

        port = next(
            (p for p in service.ports if p.port == service_port),
            None
        )
        if port is None:
            raise ValidationError(
                f"Port {service_port} not exposed by Service"
            )

        pod = self.select_endpoint(service)

        return {
            "service": service.dns_name,
            "service_ip": service.cluster_ip,
            "service_port": port.port,
            "pod": pod.name,
            "pod_ip": pod.ip,
            "target_port": port.target_port,
            "protocol": port.protocol.value,
            "status": "CONNECTED",
        }

    def connect_node_port(
        self,
        node_ip: str,
        node_port: int
    ) -> dict:
        if node_ip not in self.nodes.values():
            raise ValidationError("Unknown Kubernetes node IP")

        key = self.node_ports.get(node_port)
        if key is None:
            raise ServiceNotFoundError(
                f"NodePort not registered: {node_port}"
            )

        service = self.services[key]
        port = next(
            p for p in service.ports if p.node_port == node_port
        )

        pod = self.select_endpoint(service)

        return {
            "node_ip": node_ip,
            "node_port": node_port,
            "service": service.name,
            "pod_ip": pod.ip,
            "target_port": port.target_port,
            "status": "CONNECTED",
        }

    def connect_external(
        self, external_ip: str, service_port: int
    ) -> dict:
        service = next(
            (
                item for item in self.services.values()
                if item.external_ip == external_ip
            ),
            None
        )

        if service is None:
            raise ServiceNotFoundError(
                f"External IP not registered: {external_ip}"
            )

        port = next(
            (p for p in service.ports if p.port == service_port),
            None
        )
        if port is None:
            raise ValidationError("External port not exposed")

        if service.status != ServiceStatus.ACTIVE:
            raise NoHealthyEndpointError(
                "LoadBalancer has no healthy backends"
            )

        return self.connect(
            service.name,
            service.namespace,
            service_port
        )

    def delete_service(
        self, name: str, namespace: str
    ) -> None:
        key = self.resource_key(name, namespace)
        service = self.get_service(name, namespace)

        self.dns.unregister(service)

        for port in service.ports:
            if port.node_port is not None:
                self.node_ports.pop(port.node_port, None)

        if service.cluster_ip:
            self.cluster_allocator.release(service.cluster_ip)

        if service.external_ip:
            self.external_allocator.release(service.external_ip)

        del self.services[key]

    def report(self) -> dict:
        return {
            "pods": len(self.pods),
            "services": [
                {
                    "name": s.name,
                    "namespace": s.namespace,
                    "type": s.service_type.value,
                    "cluster_ip": s.cluster_ip,
                    "external_ip": s.external_ip,
                    "dns": s.dns_name,
                    "status": s.status.value,
                    "endpoints": s.endpoints,
                }
                for s in self.services.values()
            ],
        }


def create_demo_cluster() -> KubernetesCluster:
    cluster = KubernetesCluster()

    cluster.add_pod(
        Pod(
            name="api-7f9a1",
            namespace="production",
            labels={"app": "api", "tier": "backend"},
            ip="10.244.1.10",
            ports={"http": 8080},
        )
    )

    cluster.add_pod(
        Pod(
            name="api-8c2b3",
            namespace="production",
            labels={"app": "api", "tier": "backend"},
            ip="10.244.2.10",
            ports={"http": 8080},
        )
    )

    cluster.add_pod(
        Pod(
            name="web-5a4d2",
            namespace="production",
            labels={"app": "web"},
            ip="10.244.1.20",
            ports={"http": 3000},
        )
    )

    cluster.add_pod(
        Pod(
            name="metrics-2f1a0",
            namespace="monitoring",
            labels={"app": "metrics"},
            ip="10.244.3.10",
            ports={"metrics": 9090},
        )
    )

    cluster.create_service(
        Service(
            name="api-internal",
            namespace="production",
            selector={"app": "api"},
            service_type=ServiceType.CLUSTER_IP,
            ports=[
                ServicePort("http", 80, 8080)
            ],
        )
    )

    cluster.create_service(
        Service(
            name="web-nodeport",
            namespace="production",
            selector={"app": "web"},
            service_type=ServiceType.NODE_PORT,
            ports=[
                ServicePort("http", 80, 3000, node_port=30080)
            ],
        )
    )

    cluster.create_service(
        Service(
            name="public-api",
            namespace="production",
            selector={"app": "api"},
            service_type=ServiceType.LOAD_BALANCER,
            ports=[
                ServicePort("http", 443, 8080, node_port=30443)
            ],
        )
    )

    return cluster


def run_tests(cluster: KubernetesCluster) -> None:
    assert len(cluster.services) == 3

    service = cluster.get_service("api-internal", "production")
    assert len(service.endpoints) == 2

    assert cluster.dns.resolve(
        "api-internal.production.svc.cluster.local"
    ) == service.cluster_ip

    result = cluster.connect("api-internal", "production", 80)
    assert result["status"] == "CONNECTED"

    node_result = cluster.connect_node_port(
        "192.168.1.10", 30080
    )
    assert node_result["status"] == "CONNECTED"

    public = cluster.get_service("public-api", "production")
    assert public.external_ip is not None

    external_result = cluster.connect_external(
        public.external_ip, 443
    )
    assert external_result["status"] == "CONNECTED"

    cluster.set_pod_readiness(
        "api-7f9a1", "production", False
    )
    assert len(service.endpoints) == 1

    cluster.set_pod_readiness(
        "api-8c2b3", "production", False
    )

    try:
        cluster.connect("api-internal", "production", 80)
        raise AssertionError("Expected endpoint failure")
    except NoHealthyEndpointError:
        pass

    cluster.set_pod_readiness(
        "api-7f9a1", "production", True
    )
    assert len(service.endpoints) == 1

    try:
        cluster.create_service(
            Service(
                name="invalid-nodeport",
                namespace="production",
                selector={"app": "api"},
                service_type=ServiceType.NODE_PORT,
                ports=[
                    ServicePort("http", 80, 8080)
                ],
            )
        )
        raise AssertionError("Expected NodePort validation failure")
    except ValidationError:
        pass

    print("All Kubernetes networking tests passed.")


def main() -> None:
    random.seed(42)
    cluster = create_demo_cluster()

    print("\nKUBERNETES SERVICE INVENTORY")
    print(json.dumps(cluster.report(), indent=2))

    print("\nCLUSTER DNS LOOKUP")
    print(
        "api-internal.production.svc.cluster.local ->",
        cluster.dns.resolve(
            "api-internal.production.svc.cluster.local"
        )
    )

    print("\nCLUSTERIP CONNECTION")
    print(json.dumps(
        cluster.connect("api-internal", "production", 80),
        indent=2
    ))

    print("\nNODEPORT CONNECTION")
    print(json.dumps(
        cluster.connect_node_port("192.168.1.10", 30080),
        indent=2
    ))

    public = cluster.get_service("public-api", "production")

    print("\nLOADBALANCER CONNECTION")
    print(json.dumps(
        cluster.connect_external(public.external_ip, 443),
        indent=2
    ))

    print("\nVALIDATION")
    run_tests(cluster)

    print("\nFINAL INVENTORY")
    print(json.dumps(cluster.report(), indent=2))


if __name__ == "__main__":
    main()
