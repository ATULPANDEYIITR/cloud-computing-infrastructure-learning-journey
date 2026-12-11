#!/usr/bin/env python3
"""
Ansible Fundamentals: Inventory, Playbooks, Tasks, Modules, and Variables.

Creates a runnable Ansible project, validates its inventory and playbook
configuration, performs syntax checking, and optionally executes the playbook.

Requirements:
    Python 3.10+
    Ansible installed for syntax checking and remote execution.

Examples:
    python ansible_fundamentals.py
    python ansible_fundamentals.py --check
    python ansible_fundamentals.py --execute
    python ansible_fundamentals.py --limit web01
"""

from __future__ import annotations

import argparse
import json
import logging
import shutil
import subprocess
import sys
from dataclasses import dataclass, field
from enum import Enum
from pathlib import Path
from typing import Any


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s",
)
LOGGER = logging.getLogger("ansible_fundamentals")


class ConfigurationError(Exception):
    """Raised when automation configuration is invalid."""


class ExecutionError(Exception):
    """Raised when an Ansible operation fails."""


class TaskState(Enum):
    PENDING = "pending"
    VALIDATED = "validated"
    EXECUTED = "executed"
    FAILED = "failed"


@dataclass(frozen=True)
class Host:
    name: str
    address: str
    user: str
    port: int = 22
    variables: dict[str, Any] = field(default_factory=dict)

    def __post_init__(self) -> None:
        if not self.name.strip():
            raise ConfigurationError("Host name cannot be empty")
        if not self.address.strip():
            raise ConfigurationError(f"Missing address for {self.name}")
        if not 1 <= self.port <= 65535:
            raise ConfigurationError(f"Invalid SSH port for {self.name}")
        if not self.user.strip():
            raise ConfigurationError(f"Missing SSH user for {self.name}")


@dataclass
class Task:
    name: str
    module: str
    arguments: dict[str, Any]
    state: TaskState = TaskState.PENDING

    def validate(self) -> None:
        allowed_modules = {
            "ansible.builtin.package",
            "ansible.builtin.service",
            "ansible.builtin.copy",
            "ansible.builtin.debug",
            "ansible.builtin.file",
        }

        if self.module not in allowed_modules:
            raise ConfigurationError(
                f"Unsupported module: {self.module}"
            )

        if not self.name.strip():
            raise ConfigurationError("Task name cannot be empty")

        if not isinstance(self.arguments, dict):
            raise ConfigurationError("Task arguments must be a dictionary")

        self.state = TaskState.VALIDATED


@dataclass
class Inventory:
    groups: dict[str, list[Host]]

    def validate(self) -> None:
        if not self.groups:
            raise ConfigurationError("Inventory has no groups")

        registered: set[str] = set()

        for group, hosts in self.groups.items():
            if not group.strip() or not hosts:
                raise ConfigurationError(
                    f"Invalid or empty inventory group: {group}"
                )

            for host in hosts:
                if host.name in registered:
                    raise ConfigurationError(
                        f"Duplicate host: {host.name}"
                    )
                registered.add(host.name)

    def get_hosts(self, group: str) -> list[Host]:
        if group not in self.groups:
            raise ConfigurationError(
                f"Inventory group does not exist: {group}"
            )
        return self.groups[group]


class VariableResolver:
    """
    Demonstrates simplified variable precedence.

    Explicit extra variables override play variables, which override
    host variables, which override group variables.
    """

    @staticmethod
    def resolve(
        group_vars: dict[str, Any],
        host_vars: dict[str, Any],
        play_vars: dict[str, Any],
        extra_vars: dict[str, Any],
    ) -> dict[str, Any]:

        result: dict[str, Any] = {}

        for layer in (
            group_vars,
            host_vars,
            play_vars,
            extra_vars,
        ):
            result.update(layer)

        return result


class AnsibleProject:
    def __init__(self, directory: Path):
        self.directory = directory
        self.inventory = Inventory(
            groups={
                "webservers": [
                    Host(
                        name="web01",
                        address="192.0.2.10",
                        user="automation",
                        variables={"server_role": "primary"},
                    ),
                    Host(
                        name="web02",
                        address="192.0.2.11",
                        user="automation",
                        variables={"server_role": "secondary"},
                    ),
                ],
                "database": [
                    Host(
                        name="db01",
                        address="192.0.2.20",
                        user="automation",
                        variables={"server_role": "database"},
                    )
                ],
            }
        )

        self.tasks = [
            Task(
                name="Install Nginx",
                module="ansible.builtin.package",
                arguments={
                    "name": "{{ web_package }}",
                    "state": "present",
                },
            ),
            Task(
                name="Ensure Nginx is running",
                module="ansible.builtin.service",
                arguments={
                    "name": "{{ web_service }}",
                    "state": "started",
                    "enabled": True,
                },
            ),
            Task(
                name="Create application directory",
                module="ansible.builtin.file",
                arguments={
                    "path": "{{ application_directory }}",
                    "state": "directory",
                    "mode": "0755",
                },
            ),
            Task(
                name="Deploy application configuration",
                module="ansible.builtin.copy",
                arguments={
                    "dest": "{{ application_directory }}/application.conf",
                    "content": (
                        "environment={{ deployment_environment }}\n"
                        "role={{ server_role }}\n"
                    ),
                    "owner": "root",
                    "group": "root",
                    "mode": "0644",
                },
            ),
            Task(
                name="Display deployment information",
                module="ansible.builtin.debug",
                arguments={
                    "msg": "Deployment configured for {{ inventory_hostname }}"
                },
            ),
        ]

    def validate(self) -> None:
        self.inventory.validate()

        for task in self.tasks:
            task.validate()

        LOGGER.info(
            "Validated %d inventory groups and %d tasks",
            len(self.inventory.groups),
            len(self.tasks),
        )

    def render_inventory(self) -> str:
        lines = [
            "# Generated Ansible inventory",
            "[webservers]",
        ]

        for host in self.inventory.get_hosts("webservers"):
            lines.append(
                f"{host.name} ansible_host={host.address} "
                f"ansible_user={host.user} "
                f"ansible_port={host.port}"
            )

        lines.extend(["", "[database]"])

        for host in self.inventory.get_hosts("database"):
            lines.append(
                f"{host.name} ansible_host={host.address} "
                f"ansible_user={host.user} "
                f"ansible_port={host.port}"
            )

        lines.extend([
            "",
            "[all:vars]",
            "ansible_python_interpreter=/usr/bin/python3",
        ])

        return "\n".join(lines) + "\n"

    def render_playbook(self) -> str:
        return """---
- name: Configure web infrastructure
  hosts: webservers
  become: true
  gather_facts: true

  vars:
    web_package: nginx
    web_service: nginx
    application_directory: /opt/ansible-demo
    deployment_environment: production

  tasks:
    - name: Install Nginx
      ansible.builtin.package:
        name: "{{ web_package }}"
        state: present
      notify: Restart Nginx

    - name: Ensure Nginx is running
      ansible.builtin.service:
        name: "{{ web_service }}"
        state: started
        enabled: true

    - name: Create application directory
      ansible.builtin.file:
        path: "{{ application_directory }}"
        state: directory
        owner: root
        group: root
        mode: "0755"

    - name: Deploy application configuration
      ansible.builtin.copy:
        dest: "{{ application_directory }}/application.conf"
        content: |
          environment={{ deployment_environment }}
          hostname={{ inventory_hostname }}
        owner: root
        group: root
        mode: "0644"

    - name: Display deployment information
      ansible.builtin.debug:
        msg: "Configured {{ inventory_hostname }}"

  handlers:
    - name: Restart Nginx
      ansible.builtin.service:
        name: nginx
        state: restarted
"""

    def write_project(self) -> None:
        self.directory.mkdir(parents=True, exist_ok=True)

        files = {
            "inventory.ini": self.render_inventory(),
            "site.yml": self.render_playbook(),
            "ansible.cfg": (
                "[defaults]\n"
                "inventory = inventory.ini\n"
                "host_key_checking = True\n"
                "retry_files_enabled = False\n"
                "interpreter_python = auto_silent\n"
                "stdout_callback = default\n"
            ),
            "group_vars.json": json.dumps(
                {
                    "webservers": {
                        "web_package": "nginx",
                        "web_service": "nginx",
                    },
                    "database": {
                        "database_package": "postgresql",
                    },
                },
                indent=2,
            ) + "\n",
        }

        for filename, content in files.items():
            path = self.directory / filename
            path.write_text(content, encoding="utf-8")
            LOGGER.info("Created %s", path)

    @staticmethod
    def check_ansible() -> str | None:
        executable = shutil.which("ansible-playbook")

        if executable is None:
            LOGGER.warning(
                "Ansible is not installed. Project files were generated."
            )

        return executable

    def run_ansible(
        self,
        mode: str,
        limit: str | None = None,
    ) -> None:

        executable = self.check_ansible()

        if executable is None:
            if mode == "execute":
                raise ExecutionError(
                    "Install Ansible before executing the playbook"
                )
            return

        command = [
            executable,
            "-i",
            "inventory.ini",
            "site.yml",
        ]

        if limit:
            command.extend(["--limit", limit])

        if mode == "check":
            command.append("--check")
        elif mode == "syntax":
            command = [
                executable,
                "-i",
                "inventory.ini",
                "--syntax-check",
                "site.yml",
            ]

        LOGGER.info("Running: %s", " ".join(command))

        try:
            subprocess.run(
                command,
                cwd=self.directory,
                check=True,
                timeout=600,
            )
        except subprocess.CalledProcessError as exc:
            raise ExecutionError(
                f"Ansible returned exit code {exc.returncode}"
            ) from exc
        except subprocess.TimeoutExpired as exc:
            raise ExecutionError(
                "Ansible execution timed out"
            ) from exc

    def demonstrate_variable_precedence(self) -> None:
        resolved = VariableResolver.resolve(
            group_vars={"environment": "development"},
            host_vars={"environment": "testing"},
            play_vars={"environment": "staging"},
            extra_vars={"environment": "production"},
        )

        LOGGER.info(
            "Variable precedence demonstration: %s",
            resolved["environment"],
        )


def parse_arguments() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Ansible fundamentals project generator"
    )

    parser.add_argument(
        "--directory",
        type=Path,
        default=Path("ansible-fundamentals"),
    )

    parser.add_argument(
        "--check",
        action="store_true",
        help="Run the playbook in Ansible check mode",
    )

    parser.add_argument(
        "--execute",
        action="store_true",
        help="Execute the playbook on configured hosts",
    )

    parser.add_argument(
        "--limit",
        type=str,
        help="Restrict execution to a host or inventory group",
    )

    return parser.parse_args()


def main() -> int:
    args = parse_arguments()

    if args.check and args.execute:
        LOGGER.error("Choose either --check or --execute")
        return 2

    if args.limit and not (args.check or args.execute):
        LOGGER.error("--limit requires --check or --execute")
        return 2

    try:
        project = AnsibleProject(args.directory)

        project.validate()
        project.write_project()
        project.demonstrate_variable_precedence()

        if args.execute:
            project.run_ansible("execute", args.limit)
        elif args.check:
            project.run_ansible("check", args.limit)
        else:
            project.run_ansible("syntax")

        LOGGER.info("Project preparation completed successfully")
        return 0

    except (ConfigurationError, ExecutionError, OSError) as exc:
        LOGGER.error("%s", exc)
        return 1


if __name__ == "__main__":
    sys.exit(main())
