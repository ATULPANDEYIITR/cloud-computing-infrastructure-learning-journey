#!/usr/bin/env python3
"""Reusable Automation Engine: roles, templates, handlers, and secure vault."""

from __future__ import annotations

import argparse
import json
import logging
import os
import re
import sys
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Callable, Any

logging.basicConfig(level=logging.INFO, format="%(levelname)s: %(message)s")
LOGGER = logging.getLogger("automation")

NAME_PATTERN = re.compile(r"^[a-zA-Z0-9_-]{1,64}$")
PLACEHOLDER_PATTERN = re.compile(r"\{\{([a-zA-Z_][a-zA-Z0-9_]*)\}\}")


class AutomationError(Exception):
    """Base exception for automation failures."""


class AuthorizationError(AutomationError):
    """Raised when a role lacks the required permission."""


class ValidationError(AutomationError):
    """Raised when automation input is invalid."""


class VaultError(AutomationError):
    """Raised when a required secret is unavailable."""


@dataclass(frozen=True)
class Role:
    name: str
    permissions: frozenset[str]


@dataclass(frozen=True)
class Template:
    name: str
    handler: str
    required_permission: str
    message: str
    secret_name: str | None = None
    enabled: bool = True


@dataclass
class ExecutionResult:
    execution_id: str
    template: str
    handler: str
    status: str
    output: str
    timestamp: str


class SecretVault:
    """Read-only environment-backed secret vault."""

    @staticmethod
    def get(secret_name: str) -> str:
        if not NAME_PATTERN.fullmatch(secret_name):
            raise ValidationError("Invalid secret reference.")

        value = os.environ.get(secret_name)

        if not value:
            raise VaultError(f"Required secret '{secret_name}' is unavailable.")

        if len(value) > 4096:
            raise VaultError("Secret exceeds the permitted size.")

        return value


class HandlerRegistry:
    """Register and execute trusted automation handlers."""

    def __init__(self):
        self._handlers: dict[str, Callable[..., str]] = {}

    def register(self, name: str, handler: Callable[..., str]) -> None:
        if not NAME_PATTERN.fullmatch(name):
            raise ValidationError("Invalid handler name.")

        if name in self._handlers:
            raise ValidationError(f"Handler '{name}' already exists.")

        self._handlers[name] = handler

    def execute(self, name: str, **kwargs: Any) -> str:
        handler = self._handlers.get(name)

        if handler is None:
            raise ValidationError(f"Unknown handler: {name}")

        return handler(**kwargs)


class AutomationEngine:
    """Role-aware engine for reusable, template-driven automation."""

    def __init__(self):
        self.roles: dict[str, Role] = {}
        self.templates: dict[str, Template] = {}
        self.handlers = HandlerRegistry()
        self.vault = SecretVault()
        self.audit_log: list[dict[str, Any]] = []

        self.handlers.register("notify", self._notify_handler)
        self.handlers.register("report", self._report_handler)

        self._initialize_roles()
        self._initialize_templates()

    def _initialize_roles(self) -> None:
        self.roles = {
            "admin": Role(
                "admin",
                frozenset({"run:notify", "run:report", "manage:*"}),
            ),
            "operator": Role(
                "operator",
                frozenset({"run:notify"}),
            ),
            "analyst": Role(
                "analyst",
                frozenset({"run:report"}),
            ),
        }

    def _initialize_templates(self) -> None:
        self.templates = {
            "welcome": Template(
                name="welcome",
                handler="notify",
                required_permission="run:notify",
                message="Welcome, {{name}}. Your automation request was processed.",
                secret_name="AUTOMATION_SECRET_NOTIFY",
            ),
            "daily-report": Template(
                name="daily-report",
                handler="report",
                required_permission="run:report",
                message="Daily automation report for {{name}}.",
            ),
        }

    def register_template(self, template: Template, role: str) -> None:
        self._validate_identifier(template.name)
        self._validate_identifier(template.handler)

        if not self._has_permission(role, "manage:*"):
            raise AuthorizationError("Template management permission denied.")

        if template.name in self.templates:
            raise ValidationError("Template already exists.")

        if template.handler not in self.handlers._handlers:
            raise ValidationError("Template references an unknown handler.")

        if len(template.message) > 2000:
            raise ValidationError("Template message is too long.")

        if template.secret_name:
            self._validate_identifier(template.secret_name)

        self.templates[template.name] = template

    @staticmethod
    def _validate_identifier(value: str) -> None:
        if not isinstance(value, str) or not NAME_PATTERN.fullmatch(value):
            raise ValidationError("Invalid identifier.")

    def _has_permission(self, role: str, permission: str) -> bool:
        assigned_role = self.roles.get(role)

        if assigned_role is None:
            return False

        return (
            permission in assigned_role.permissions
            or "manage:*" in assigned_role.permissions
        )

    @staticmethod
    def _render_template(message: str, values: dict[str, str]) -> str:
        placeholders = set(PLACEHOLDER_PATTERN.findall(message))

        if not placeholders.issubset(values.keys()):
            raise ValidationError("Template contains unresolved placeholders.")

        if any(not isinstance(v, str) for v in values.values()):
            raise ValidationError("Template values must be strings.")

        if any(len(v) > 500 for v in values.values()):
            raise ValidationError("Template value exceeds the size limit.")

        return PLACEHOLDER_PATTERN.sub(
            lambda match: values[match.group(1)],
            message,
        )

    def _notify_handler(self, message: str, secret: str) -> str:
        # Demonstration handler: never transmit or display the secret.
        if not secret:
            raise VaultError("Notification authentication is unavailable.")

        return json.dumps({
            "handler": "notify",
            "delivery": "simulated",
            "message": message,
            "authenticated": True,
        })

    def _report_handler(self, message: str) -> str:
        return json.dumps({
            "handler": "report",
            "status": "generated",
            "message": message,
            "generated_at": datetime.now(timezone.utc).isoformat(),
        })

    def execute(
        self,
        template_name: str,
        role_name: str,
        name: str,
    ) -> ExecutionResult:

        execution_id = os.urandom(12).hex()
        timestamp = datetime.now(timezone.utc).isoformat()

        try:
            self._validate_identifier(template_name)
            self._validate_identifier(role_name)

            if not isinstance(name, str) or not name.strip():
                raise ValidationError("Name cannot be empty.")

            if len(name) > 500 or any(ord(c) < 32 for c in name):
                raise ValidationError("Invalid name.")

            template = self.templates.get(template_name)

            if template is None or not template.enabled:
                raise ValidationError("Template unavailable.")

            if not self._has_permission(
                role_name,
                template.required_permission,
            ):
                raise AuthorizationError("Role lacks execution permission.")

            message = self._render_template(
                template.message,
                {"name": name.strip()},
            )

            kwargs: dict[str, Any] = {"message": message}

            if template.secret_name:
                kwargs["secret"] = self.vault.get(template.secret_name)

            output = self.handlers.execute(template.handler, **kwargs)

            result = ExecutionResult(
                execution_id=execution_id,
                template=template_name,
                handler=template.handler,
                status="success",
                output=output,
                timestamp=timestamp,
            )

            self._audit(result, role_name)
            return result

        except AutomationError as exc:
            result = ExecutionResult(
                execution_id=execution_id,
                template=template_name,
                handler="unknown",
                status="failed",
                output=str(exc),
                timestamp=timestamp,
            )

            self._audit(result, role_name)
            raise

    def _audit(self, result: ExecutionResult, role: str) -> None:
        self.audit_log.append({
            "execution_id": result.execution_id,
            "template": result.template,
            "handler": result.handler,
            "role": role,
            "status": result.status,
            "timestamp": result.timestamp,
        })

    def list_templates(self) -> list[dict[str, str]]:
        return [
            {
                "name": template.name,
                "handler": template.handler,
                "permission": template.required_permission,
                "enabled": str(template.enabled),
            }
            for template in self.templates.values()
        ]


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Role-based reusable automation engine."
    )

    subparsers = parser.add_subparsers(dest="command", required=True)

    subparsers.add_parser("list", help="List available templates.")

    run_parser = subparsers.add_parser("run", help="Execute an automation.")
    run_parser.add_argument("template")
    run_parser.add_argument("role")
    run_parser.add_argument("name")

    args = parser.parse_args()
    engine = AutomationEngine()

    try:
        if args.command == "list":
            print(json.dumps(engine.list_templates(), indent=2))
            return 0

        result = engine.execute(
            args.template,
            args.role,
            args.name,
        )

        print(json.dumps(result.__dict__, indent=2))
        return 0

    except AutomationError as exc:
        LOGGER.error("%s", exc)
        return 1
    except KeyboardInterrupt:
        LOGGER.error("Execution interrupted.")
        return 130
    except Exception:
        LOGGER.exception("Unexpected automation failure.")
        return 1


if __name__ == "__main__":
    sys.exit(main())
