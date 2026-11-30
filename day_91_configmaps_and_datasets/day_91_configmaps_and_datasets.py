#!/usr/bin/env python3
"""
ConfigMaps and Secrets: Configuration Management Simulator

Demonstrates:
- Configuration separation from application code
- ConfigMap and Secret management
- Environment-variable injection
- Configuration precedence
- Secret masking and access control
- Validation and immutable configuration
- Configuration versioning and rotation
- Application configuration reload
- Audit logging and failure handling

Run: python config_management.py
"""

from __future__ import annotations

import hashlib
import json
import logging
import os
import re
import secrets as secure_random
from dataclasses import dataclass, field
from enum import Enum
from typing import Any


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)

logger = logging.getLogger("configuration-manager")


class ConfigurationError(Exception):
    """Base configuration exception."""


class AccessDenied(ConfigurationError):
    """Raised when an identity lacks permission."""


class ValidationError(ConfigurationError):
    """Raised when configuration is invalid."""


class ImmutableResourceError(ConfigurationError):
    """Raised when modifying an immutable resource."""


class ResourceType(Enum):
    CONFIG_MAP = "ConfigMap"
    SECRET = "Secret"


class Permission(Enum):
    READ = "read"
    WRITE = "write"
    DELETE = "delete"


@dataclass(frozen=True)
class Identity:
    name: str
    permissions: frozenset[Permission]


@dataclass
class ConfigurationResource:
    name: str
    namespace: str
    data: dict[str, str]
    immutable: bool = False
    version: int = 1
    labels: dict[str, str] = field(default_factory=dict)

    def __post_init__(self):
        if not self.name or not re.fullmatch(
            r"[a-z0-9]([-a-z0-9]*[a-z0-9])?",
            self.name
        ):
            raise ValidationError("Invalid resource name.")

        if not self.namespace:
            raise ValidationError("Namespace is required.")

        if not self.data:
            raise ValidationError("Resource data cannot be empty.")

        for key, value in self.data.items():
            if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key):
                raise ValidationError(f"Invalid configuration key: {key}")

            if not isinstance(value, str):
                raise ValidationError("Configuration values must be strings.")


@dataclass
class ConfigMap(ConfigurationResource):
    """Stores non-sensitive application configuration."""


@dataclass
class Secret(ConfigurationResource):
    """Stores sensitive configuration values."""

    def fingerprint(self) -> str:
        """Return a non-reversible fingerprint without exposing values."""
        payload = json.dumps(
            self.data,
            sort_keys=True
        ).encode()

        return hashlib.sha256(payload).hexdigest()


@dataclass(frozen=True)
class AuditEvent:
    identity: str
    operation: str
    resource: str
    result: str


class ConfigurationStore:
    def __init__(self):
        self.config_maps: dict[tuple[str, str], ConfigMap] = {}
        self.secrets: dict[tuple[str, str], Secret] = {}
        self.audit_log: list[AuditEvent] = {}

    def _audit(self, identity, operation, resource, result):
        self.audit_log.append(
            AuditEvent(identity, operation, resource, result)
        )

    def _authorize(self, identity, permission):
        if permission not in identity.permissions:
            raise AccessDenied(
                f"{identity.name} cannot perform {permission.value}."
            )

    def create(self, resource, identity):
        self._authorize(identity, Permission.WRITE)

        collection = (
            self.secrets
            if isinstance(resource, Secret)
            else self.config_maps
        )

        key = (resource.namespace, resource.name)

        if key in collection:
            raise ConfigurationError(
                f"Resource already exists: {resource.name}"
            )

        collection[key] = resource

        self._audit(
            identity.name,
            "CREATE",
            resource.name,
            "SUCCESS"
        )

    def get(self, resource_type, namespace, name, identity):
        self._authorize(identity, Permission.READ)

        collection = (
            self.secrets
            if resource_type == ResourceType.SECRET
            else self.config_maps
        )

        key = (namespace, name)

        if key not in collection:
            self._audit(identity.name, "READ", name, "NOT_FOUND")
            raise ConfigurationError("Resource not found.")

        resource = collection[key]

        self._audit(identity.name, "READ", name, "SUCCESS")

        if isinstance(resource, Secret):
            logger.info(
                "Secret accessed: %s/%s",
                namespace,
                name
            )

        return resource

    def update(self, resource_type, namespace, name, new_data, identity):
        self._authorize(identity, Permission.WRITE)

        collection = (
            self.secrets
            if resource_type == ResourceType.SECRET
            else self.config_maps
        )

        key = (namespace, name)

        if key not in collection:
            raise ConfigurationError("Resource not found.")

        resource = collection[key]

        if resource.immutable:
            raise ImmutableResourceError(
                "Immutable resources cannot be modified."
            )

        replacement = type(resource)(
            name=resource.name,
            namespace=resource.namespace,
            data=new_data,
            immutable=resource.immutable,
            version=resource.version + 1,
            labels=resource.labels.copy()
        )

        collection[key] = replacement

        self._audit(
            identity.name,
            "UPDATE",
            name,
            "SUCCESS"
        )

        return replacement

    def delete(self, resource_type, namespace, name, identity):
        self._authorize(identity, Permission.DELETE)

        collection = (
            self.secrets
            if resource_type == ResourceType.SECRET
            else self.config_maps
        )

        key = (namespace, name)

        if key not in collection:
            raise ConfigurationError("Resource not found.")

        del collection[key]

        self._audit(identity.name, "DELETE", name, "SUCCESS")

    def describe(self, resource_type, namespace, name, identity):
        resource = self.get(
            resource_type,
            namespace,
            name,
            identity
        )

        return {
            "name": resource.name,
            "namespace": resource.namespace,
            "type": resource_type.value,
            "version": resource.version,
            "immutable": resource.immutable,
            "keys": list(resource.data.keys()),
            "values": (
                {key: "***REDACTED***" for key in resource.data}
                if isinstance(resource, Secret)
                else resource.data.copy()
            )
        }


class ConfigurationResolver:
    """
    Resolution precedence:
    1. Explicit runtime overrides
    2. Injected environment variables
    3. ConfigMap values
    4. Default values
    """

    REQUIRED_KEYS = {
        "APP_PORT",
        "DATABASE_HOST",
        "DATABASE_NAME"
    }

    def __init__(self, defaults=None):
        self.defaults = defaults or {}

    def resolve(
        self,
        config_map,
        secret,
        environment=None,
        overrides=None
    ):
        result = self.defaults.copy()

        result.update(config_map.data)

        if secret:
            result.update(secret.data)

        result.update(environment or {})
        result.update(overrides or {})

        self.validate(result)

        return result

    def validate(self, config):
        missing = self.REQUIRED_KEYS - config.keys()

        if missing:
            raise ValidationError(
                f"Missing required configuration: {sorted(missing)}"
            )

        try:
            port = int(config["APP_PORT"])
        except (ValueError, TypeError):
            raise ValidationError("APP_PORT must be an integer.")

        if not 1 <= port <= 65535:
            raise ValidationError("APP_PORT must be between 1 and 65535.")

        if not config["DATABASE_HOST"].strip():
            raise ValidationError("DATABASE_HOST cannot be empty.")

        if not config["DATABASE_NAME"].strip():
            raise ValidationError("DATABASE_NAME cannot be empty.")

        if "DATABASE_PASSWORD" in config:
            if not config["DATABASE_PASSWORD"]:
                raise ValidationError("Database password cannot be empty.")

        return True


class Application:
    def __init__(self, name, resolver):
        self.name = name
        self.resolver = resolver
        self.configuration = {}
        self.configuration_version = 0

    def load_configuration(
        self,
        config_map,
        secret,
        environment=None
    ):
        # Build and validate a candidate before replacing live state.
        candidate = self.resolver.resolve(
            config_map,
            secret,
            environment
        )

        self.configuration = candidate
        self.configuration_version += 1

        logger.info(
            "%s loaded configuration version %d",
            self.name,
            self.configuration_version
        )

    def get_setting(self, key):
        if key not in self.configuration:
            raise ConfigurationError(
                f"Configuration key unavailable: {key}"
            )

        return self.configuration[key]

    def diagnostics(self):
        safe = {}

        for key, value in self.configuration.items():
            if any(
                word in key.upper()
                for word in ("PASSWORD", "TOKEN", "SECRET", "KEY")
            ):
                safe[key] = "***REDACTED***"
            else:
                safe[key] = value

        return {
            "application": self.name,
            "version": self.configuration_version,
            "configuration": safe
        }


class SecretRotation:
    """Demonstrates replacement of credentials without exposing them."""

    @staticmethod
    def generate_database_password(length=32):
        if length < 16:
            raise ValidationError(
                "Generated passwords must contain at least 16 characters."
            )

        alphabet = (
            "abcdefghijklmnopqrstuvwxyz"
            "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
            "0123456789"
            "!@#$%^&*()-_=+"
        )

        return "".join(
            secure_random.choice(alphabet)
            for _ in range(length)
        )


def demonstrate():
    administrator = Identity(
        "administrator",
        frozenset({
            Permission.READ,
            Permission.WRITE,
            Permission.DELETE
        })
    )

    application_identity = Identity(
        "orders-service",
        frozenset({Permission.READ})
    )

    store = ConfigurationStore()

    config_map = ConfigMap(
        name="orders-config",
        namespace="production",
        data={
            "APP_PORT": "8080",
            "DATABASE_HOST": "postgres.internal",
            "DATABASE_NAME": "orders",
            "LOG_LEVEL": "INFO",
            "CACHE_ENABLED": "true"
        },
        labels={"environment": "production"}
    )

    database_secret = Secret(
        name="orders-database",
        namespace="production",
        data={
            "DATABASE_USER": "orders_app",
            "DATABASE_PASSWORD": "Initial-Database-Password-2026"
        }
    )

    store.create(config_map, administrator)
    store.create(database_secret, administrator)

    loaded_config = store.get(
        ResourceType.CONFIG_MAP,
        "production",
        "orders-config",
        application_identity
    )

    loaded_secret = store.get(
        ResourceType.SECRET,
        "production",
        "orders-database",
        application_identity
    )

    resolver = ConfigurationResolver(
        defaults={"LOG_LEVEL": "WARNING"}
    )

    application = Application(
        "orders-api",
        resolver
    )

    application.load_configuration(
        loaded_config,
        loaded_secret,
        environment={
            "LOG_LEVEL": "DEBUG"
        }
    )

    print("\nAPPLICATION CONFIGURATION")
    print(json.dumps(application.diagnostics(), indent=2))

    print("\nCONFIGURATION PRECEDENCE")
    print("APP_PORT:", application.get_setting("APP_PORT"))
    print("LOG_LEVEL:", application.get_setting("LOG_LEVEL"))

    print("\nSECRET RESOURCE DESCRIPTION")
    print(
        json.dumps(
            store.describe(
                ResourceType.SECRET,
                "production",
                "orders-database",
                administrator
            ),
            indent=2
        )
    )

    print("\nSECRET ROTATION")

    new_password = SecretRotation.generate_database_password()

    updated_secret = store.update(
        ResourceType.SECRET,
        "production",
        "orders-database",
        {
            "DATABASE_USER": "orders_app",
            "DATABASE_PASSWORD": new_password
        },
        administrator
    )

    application.load_configuration(
        loaded_config,
        updated_secret
    )

    assert application.get_setting("DATABASE_PASSWORD") == new_password

    print("Credential rotation completed.")
    print("New configuration version:", application.configuration_version)

    print("\nFAILURE HANDLING")

    try:
        store.update(
            ResourceType.CONFIG_MAP,
            "production",
            "orders-config",
            {"APP_PORT": "invalid"},
            administrator
        )

        resolver.validate(
            {"APP_PORT": "invalid"}
        )

    except ValidationError as error:
        print("Validation failure:", error)

    try:
        store.get(
            ResourceType.SECRET,
            "production",
            "orders-database",
            Identity("unauthorized-user", frozenset())
        )

    except AccessDenied as error:
        print("Access control failure:", error)

    print("\nAUDIT EVENTS")

    for event in store.audit_log:
        print(
            f"{event.identity}: "
            f"{event.operation} "
            f"{event.resource} "
            f"{event.result}"
        )

    print("\nALL ASSERTIONS PASSED")


if __name__ == "__main__":
    demonstrate()
