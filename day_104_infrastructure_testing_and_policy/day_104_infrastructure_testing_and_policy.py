#!/usr/bin/env python3
"""
Infrastructure Testing and Policy-as-Code Validator.

Validates infrastructure resources against security, configuration,
compliance, and operational policies.
"""

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Any


ALLOWED_TYPES = {"compute", "database", "storage", "network"}
ALLOWED_ENVIRONMENTS = {"development", "staging", "production"}
REQUIRED_TAGS = {"owner", "environment"}
FORBIDDEN_PORTS = {22, 3389}
ALLOWED_PUBLIC_PORTS = {80, 443}
MAX_RESOURCES = 10000


class InfrastructureValidator:
    def __init__(self):
        self.findings = []

    def add_finding(self, resource_id, code, severity, message):
        self.findings.append({
            "resource_id": resource_id,
            "code": code,
            "severity": severity,
            "message": message
        })

    @staticmethod
    def valid_port(port):
        return (
            isinstance(port, int)
            and not isinstance(port, bool)
            and 1 <= port <= 65535
        )

    def validate_resource(self, resource, index):
        if not isinstance(resource, dict):
            self.add_finding(
                f"index-{index}",
                "INVALID_RESOURCE",
                "ERROR",
                "Resource must be a JSON object."
            )
            return

        resource_id = resource.get("id", f"index-{index}")

        if not isinstance(resource_id, str) or not resource_id.strip():
            resource_id = f"index-{index}"
            self.add_finding(
                resource_id,
                "INVALID_ID",
                "ERROR",
                "Resource ID must be a non-empty string."
            )

        resource_type = resource.get("type")

        if resource_type not in ALLOWED_TYPES:
            self.add_finding(
                resource_id,
                "INVALID_RESOURCE_TYPE",
                "ERROR",
                f"Resource type must be one of {sorted(ALLOWED_TYPES)}."
            )
            return

        tags = resource.get("tags", {})

        if not isinstance(tags, dict):
            self.add_finding(
                resource_id,
                "INVALID_TAGS",
                "ERROR",
                "Tags must be a JSON object."
            )
            tags = {}

        for tag in REQUIRED_TAGS:
            value = tags.get(tag)

            if not isinstance(value, str) or not value.strip():
                self.add_finding(
                    resource_id,
                    "MISSING_REQUIRED_TAG",
                    "ERROR",
                    f"Required tag '{tag}' is missing or empty."
                )

        environment = tags.get("environment")

        if (
            isinstance(environment, str)
            and environment.strip()
            and environment not in ALLOWED_ENVIRONMENTS
        ):
            self.add_finding(
                resource_id,
                "INVALID_ENVIRONMENT",
                "ERROR",
                "Environment must be development, staging, or production."
            )

        public_access = resource.get("public_access")

        if not isinstance(public_access, bool):
            self.add_finding(
                resource_id,
                "INVALID_PUBLIC_ACCESS",
                "ERROR",
                "public_access must be a boolean."
            )
        else:
            if (
                public_access
                and resource_type in {"database", "storage"}
            ):
                self.add_finding(
                    resource_id,
                    "PUBLIC_RESOURCE_EXPOSURE",
                    "ERROR",
                    "Database and storage resources must not be publicly accessible."
                )

            if (
                public_access
                and environment == "production"
            ):
                self.add_finding(
                    resource_id,
                    "PUBLIC_PRODUCTION_RESOURCE",
                    "ERROR",
                    "Production resources must not be publicly accessible."
                )

        encryption = resource.get("encryption_enabled")

        if not isinstance(encryption, bool):
            self.add_finding(
                resource_id,
                "INVALID_ENCRYPTION_SETTING",
                "ERROR",
                "encryption_enabled must be a boolean."
            )
        elif (
            resource_type in {"database", "storage"}
            and not encryption
        ):
            self.add_finding(
                resource_id,
                "ENCRYPTION_REQUIRED",
                "ERROR",
                "Database and storage resources require encryption."
            )

        ports = resource.get("open_ports", [])

        if not isinstance(ports, list):
            self.add_finding(
                resource_id,
                "INVALID_PORT_LIST",
                "ERROR",
                "open_ports must be an array."
            )
            ports = []

        seen_ports = set()

        for port in ports:
            if not self.valid_port(port):
                self.add_finding(
                    resource_id,
                    "INVALID_PORT",
                    "ERROR",
                    f"Invalid network port: {port!r}."
                )
                continue

            if port in seen_ports:
                self.add_finding(
                    resource_id,
                    "DUPLICATE_PORT",
                    "WARNING",
                    f"Port {port} appears more than once."
                )
                continue

            seen_ports.add(port)

            if port in FORBIDDEN_PORTS:
                self.add_finding(
                    resource_id,
                    "ADMIN_PORT_EXPOSED",
                    "ERROR",
                    f"Administrative port {port} must not be exposed."
                )

            elif port not in ALLOWED_PUBLIC_PORTS:
                self.add_finding(
                    resource_id,
                    "UNAPPROVED_PORT",
                    "WARNING",
                    f"Port {port} requires explicit security approval."
                )

    def validate(self, document):
        self.findings = []

        if not isinstance(document, dict):
            raise ValueError("Input must be a JSON object.")

        resources = document.get("resources")

        if not isinstance(resources, list):
            raise ValueError("'resources' must be an array.")

        if len(resources) > MAX_RESOURCES:
            raise ValueError(
                f"Maximum supported resources: {MAX_RESOURCES}."
            )

        seen_ids = set()

        for index, resource in enumerate(resources):
            if isinstance(resource, dict):
                resource_id = resource.get("id")

                if isinstance(resource_id, str) and resource_id.strip():
                    if resource_id in seen_ids:
                        self.add_finding(
                            resource_id,
                            "DUPLICATE_RESOURCE_ID",
                            "ERROR",
                            "Resource IDs must be unique."
                        )
                    else:
                        seen_ids.add(resource_id)

            self.validate_resource(resource, index)

        errors = sum(
            finding["severity"] == "ERROR"
            for finding in self.findings
        )

        warnings = sum(
            finding["severity"] == "WARNING"
            for finding in self.findings
        )

        return {
            "status": "FAILED" if errors else "PASSED",
            "total_resources": len(resources),
            "total_findings": len(self.findings),
            "errors": errors,
            "warnings": warnings,
            "findings": self.findings
        }


def main():
    parser = argparse.ArgumentParser(
        description="Infrastructure policy-as-code validator."
    )
    parser.add_argument(
        "input",
        help="Path to infrastructure JSON configuration."
    )
    args = parser.parse_args()

    try:
        path = Path(args.input)

        if not path.is_file():
            raise FileNotFoundError("Input file does not exist.")

        if path.stat().st_size > 10 * 1024 * 1024:
            raise ValueError("Input file exceeds the 10 MB limit.")

        document = json.loads(path.read_text(encoding="utf-8"))

        validator = InfrastructureValidator()
        result = validator.validate(document)

        print(json.dumps(result, indent=2))

        sys.exit(1 if result["status"] == "FAILED" else 0)

    except (OSError, UnicodeError, json.JSONDecodeError, ValueError) as exc:
        print(
            json.dumps({
                "status": "INPUT_ERROR",
                "message": str(exc)
            }),
            file=sys.stderr
        )
        sys.exit(2)


if __name__ == "__main__":
    main()
