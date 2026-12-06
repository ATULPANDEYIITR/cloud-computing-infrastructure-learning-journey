#!/usr/bin/env python3
"""
Terraform Fundamentals: Providers, Resources, Variables, Outputs,
and Infrastructure Execution Workflow.

A standard-library Terraform CLI automation and validation utility.
Requires Terraform CLI and an existing Terraform configuration.
"""

from __future__ import annotations

import argparse
import json
import logging
import os
import shutil
import subprocess
import sys
from dataclasses import asdict, dataclass
from enum import Enum
from pathlib import Path
from typing import Any


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s",
)
LOGGER = logging.getLogger("terraform_fundamentals")


class TerraformError(Exception):
    """Base exception for Terraform workflow failures."""


class ValidationError(TerraformError):
    """Raised when configuration validation fails."""


class ExecutionError(TerraformError):
    """Raised when a Terraform command fails."""


class WorkflowStage(Enum):
    INITIALIZED = "initialized"
    VALIDATED = "validated"
    PLANNED = "planned"
    APPLIED = "applied"
    DESTROYED = "destroyed"


@dataclass(frozen=True)
class TerraformVariable:
    name: str
    value: Any
    expected_type: str
    sensitive: bool = False


@dataclass
class WorkflowResult:
    stage: str
    command: list[str]
    return_code: int
    output: str


@dataclass
class Resource:
    resource_type: str
    name: str
    provider: str
    attributes: dict[str, Any]


class VariableValidator:
    """Validates Terraform input variables."""

    SUPPORTED_TYPES = {
        "string": str,
        "number": (int, float),
        "bool": bool,
        "list": list,
        "map": dict,
    }

    @classmethod
    def validate(cls, variable: TerraformVariable) -> None:
        if not variable.name.isidentifier():
            raise ValidationError(
                f"Invalid Terraform variable name: {variable.name}"
            )

        expected = cls.SUPPORTED_TYPES.get(variable.expected_type)

        if expected is None:
            raise ValidationError(
                f"Unsupported variable type: {variable.expected_type}"
            )

        if variable.expected_type == "number":
            valid = (
                isinstance(variable.value, (int, float))
                and not isinstance(variable.value, bool)
            )
        else:
            valid = isinstance(variable.value, expected)

        if not valid:
            raise ValidationError(
                f"Variable '{variable.name}' must be "
                f"of type {variable.expected_type}"
            )


class TerraformConfiguration:
    """Represents providers, resources, variables, and outputs."""

    def __init__(self, name: str):
        self.name = name
        self.providers: set[str] = set()
        self.resources: dict[str, Resource] = {}
        self.variables: dict[str, TerraformVariable] = {}
        self.outputs: dict[str, str] = {}

    def add_provider(self, provider: str) -> None:
        if not provider or not provider.replace("_", "").isalnum():
            raise ValidationError("Invalid provider identifier")

        self.providers.add(provider)

    def add_variable(self, variable: TerraformVariable) -> None:
        VariableValidator.validate(variable)

        if variable.name in self.variables:
            raise ValidationError(
                f"Duplicate variable: {variable.name}"
            )

        self.variables[variable.name] = variable

    def add_resource(self, resource: Resource) -> None:
        if resource.provider not in self.providers:
            raise ValidationError(
                f"Provider '{resource.provider}' is not configured"
            )

        if not resource.resource_type or not resource.name:
            raise ValidationError("Resource type and name are required")

        if not resource.name.replace("_", "").isalnum():
            raise ValidationError("Invalid resource name")

        address = f"{resource.resource_type}.{resource.name}"

        if address in self.resources:
            raise ValidationError(f"Duplicate resource: {address}")

        self.resources[address] = resource

    def add_output(self, name: str, expression: str) -> None:
        if not name.isidentifier() or not expression.strip():
            raise ValidationError("Invalid output definition")

        if name in self.outputs:
            raise ValidationError(f"Duplicate output: {name}")

        self.outputs[name] = expression

    def validate(self) -> None:
        if not self.providers:
            raise ValidationError("At least one provider is required")

        for resource in self.resources.values():
            if resource.provider not in self.providers:
                raise ValidationError(
                    f"Missing provider for {resource.name}"
                )

    def summary(self) -> dict[str, Any]:
        return {
            "configuration": self.name,
            "providers": sorted(self.providers),
            "resources": {
                address: {
                    "provider": resource.provider,
                    "attributes": resource.attributes,
                }
                for address, resource in self.resources.items()
            },
            "variables": {
                name: {
                    "type": variable.expected_type,
                    "sensitive": variable.sensitive,
                    "value": (
                        "[REDACTED]"
                        if variable.sensitive
                        else variable.value
                    ),
                }
                for name, variable in self.variables.items()
            },
            "outputs": self.outputs,
        }


class TerraformRunner:
    """Executes Terraform commands without invoking a shell."""

    ALLOWED_COMMANDS = {
        "init",
        "validate",
        "plan",
        "apply",
        "destroy",
        "output",
        "fmt",
        "version",
    }

    def __init__(
        self,
        working_directory: Path,
        timeout: int = 300,
    ):
        self.directory = working_directory.resolve()
        self.timeout = timeout
        self.executable = shutil.which("terraform")

        if not self.directory.is_dir():
            raise ValidationError(
                f"Directory does not exist: {self.directory}"
            )

        if not self.executable:
            raise ExecutionError(
                "Terraform CLI was not found in PATH"
            )

        if not any(self.directory.glob("*.tf")):
            raise ValidationError(
                "No Terraform configuration files found"
            )

    def execute(
        self,
        command: str,
        arguments: list[str] | None = None,
        sensitive: bool = False,
    ) -> WorkflowResult:
        if command not in self.ALLOWED_COMMANDS:
            raise ValidationError(
                f"Unsupported Terraform command: {command}"
            )

        arguments = arguments or []

        if any("\x00" in argument for argument in arguments):
            raise ValidationError("Invalid command argument")

        if command == "apply" and "-auto-approve" in arguments:
            raise ValidationError(
                "Automatic approval is disabled by this runner"
            )

        if command == "destroy" and "-auto-approve" in arguments:
            raise ValidationError(
                "Automatic destruction is disabled"
            )

        if command == "init" and "-backend=false" in arguments:
            LOGGER.warning("Terraform remote backend is disabled")

        if command == "plan":
            forbidden = {"-destroy", "-refresh-only"}
            if forbidden.intersection(arguments):
                LOGGER.warning(
                    "Plan contains a special execution mode"
                )

        command_line = [
            self.executable,
            command,
            *arguments,
        ]

        LOGGER.info("Executing Terraform command: %s", command)

        try:
            result = subprocess.run(
                command_line,
                cwd=self.directory,
                capture_output=True,
                text=True,
                timeout=self.timeout,
                check=False,
                shell=False,
            )
        except subprocess.TimeoutExpired as exc:
            raise ExecutionError(
                f"Terraform command timed out: {command}"
            ) from exc
        except OSError as exc:
            raise ExecutionError(
                f"Unable to execute Terraform: {exc}"
            ) from exc

        output = result.stdout

        if result.stderr:
            LOGGER.warning(
                "Terraform stderr: %s",
                result.stderr[:2000],
            )

        if result.returncode != 0:
            raise ExecutionError(
                f"Terraform {command} failed "
                f"with exit code {result.returncode}: "
                f"{result.stderr[:2000]}"
            )

        if sensitive:
            output = "[OUTPUT SUPPRESSED: SENSITIVE DATA]"

        return WorkflowResult(
            stage=command,
            command=[self.executable, command],
            return_code=result.returncode,
            output=output,
        )


class TerraformWorkflow:
    """Controls the infrastructure execution lifecycle."""

    TRANSITIONS = {
        WorkflowStage.INITIALIZED: {
            WorkflowStage.VALIDATED
        },
        WorkflowStage.VALIDATED: {
            WorkflowStage.PLANNED
        },
        WorkflowStage.PLANNED: {
            WorkflowStage.APPLIED
        },
        WorkflowStage.APPLIED: {
            WorkflowStage.DESTROYED
        },
        WorkflowStage.DESTROYED: set(),
    }

    def __init__(self, runner: TerraformRunner):
        self.runner = runner
        self.stage = WorkflowStage.INITIALIZED
        self.history: list[WorkflowResult] = []

    def transition(self, target: WorkflowStage) -> None:
        if target not in self.TRANSITIONS[self.stage]:
            raise ValidationError(
                f"Invalid transition: {self.stage.value} "
                f"to {target.value}"
            )

        self.stage = target

    def initialize(self) -> WorkflowResult:
        result = self.runner.execute("init")
        self.history.append(result)
        return result

    def validate(self) -> WorkflowResult:
        if self.stage != WorkflowStage.INITIALIZED:
            raise ValidationError("Initialization is required")

        result = self.runner.execute("validate")
        self.transition(WorkflowStage.VALIDATED)
        self.history.append(result)
        return result

    def plan(self) -> WorkflowResult:
        if self.stage != WorkflowStage.VALIDATED:
            raise ValidationError("Validation is required")

        result = self.runner.execute("plan")
        self.transition(WorkflowStage.PLANNED)
        self.history.append(result)
        return result

    def apply(self) -> WorkflowResult:
        if self.stage != WorkflowStage.PLANNED:
            raise ValidationError("A successful plan is required")

        result = self.runner.execute("apply")
        self.transition(WorkflowStage.APPLIED)
        self.history.append(result)
        return result

    def destroy(self) -> WorkflowResult:
        if self.stage != WorkflowStage.APPLIED:
            raise ValidationError(
                "Only applied infrastructure can be destroyed"
            )

        result = self.runner.execute("destroy")
        self.transition(WorkflowStage.DESTROYED)
        self.history.append(result)
        return result

    def report(self) -> dict[str, Any]:
        return {
            "current_stage": self.stage.value,
            "history": [
                asdict(item) for item in self.history
            ],
        }


def run_self_tests() -> None:
    config = TerraformConfiguration("development")

    config.add_provider("aws")

    config.add_variable(
        TerraformVariable(
            "region",
            "ap-south-1",
            "string",
        )
    )

    config.add_variable(
        TerraformVariable(
            "instance_count",
            2,
            "number",
        )
    )

    config.add_variable(
        TerraformVariable(
            "access_token",
            "example-secret",
            "string",
            sensitive=True,
        )
    )

    config.add_resource(
        Resource(
            "aws_instance",
            "application",
            "aws",
            {
                "ami": "ami-0123456789abcdef0",
                "instance_type": "t3.micro",
            },
        )
    )

    config.add_output(
        "instance_id",
        "aws_instance.application.id",
    )

    config.validate()

    assert len(config.providers) == 1
    assert len(config.resources) == 1
    assert len(config.variables) == 3
    assert "REDACTED" in json.dumps(config.summary())

    try:
        VariableValidator.validate(
            TerraformVariable("count", True, "number")
        )
        raise AssertionError("Boolean must not pass number validation")
    except ValidationError:
        pass

    try:
        config.add_resource(
            Resource("aws_instance", "invalid", "azure", {})
        )
        raise AssertionError("Unconfigured provider must fail")
    except ValidationError:
        pass

    print("All Python validation tests passed.")
    print(json.dumps(config.summary(), indent=2))


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Terraform infrastructure workflow manager"
    )

    parser.add_argument(
        "--directory",
        type=Path,
        default=Path("."),
        help="Terraform configuration directory",
    )

    parser.add_argument(
        "--action",
        choices=[
            "test",
            "init",
            "validate",
            "plan",
            "apply",
            "destroy",
            "output",
            "fmt",
        ],
        default="test",
    )

    args = parser.parse_args()

    if args.action == "test":
        run_self_tests()
        return 0

    try:
        runner = TerraformRunner(args.directory)

        if args.action == "fmt":
            result = runner.execute("fmt", ["-check", "-recursive"])
            print(result.output)
            return 0

        workflow = TerraformWorkflow(runner)

        if args.action == "init":
            result = workflow.initialize()
        else:
            workflow.initialize()
            workflow.validate()

            if args.action == "validate":
                result = workflow.history[-1]
            else:
                workflow.plan()

                if args.action == "plan":
                    result = workflow.history[-1]
                elif args.action == "apply":
                    result = workflow.apply()
                elif args.action == "destroy":
                    result = workflow.apply()
                    result = workflow.destroy()
                elif args.action == "output":
                    result = runner.execute("output", ["-json"])
                else:
                    raise ValidationError("Unsupported action")

        print(result.output)
        print(json.dumps(workflow.report(), indent=2))

        return 0

    except TerraformError as exc:
        LOGGER.error("%s", exc)
        return 1


if __name__ == "__main__":
    sys.exit(main())
