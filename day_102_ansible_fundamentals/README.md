# Ansible Fundamentals: Inventories, Playbooks, Tasks, Modules and Variables

## 1. Technical Scope

Ansible is an agentless automation and configuration-management system. It manages remote systems through connection mechanisms such as SSH and uses modules to perform operations on managed hosts.

Ansible automation is generally declarative. The administrator describes the desired state of infrastructure, and Ansible executes tasks to move managed systems towards that state.

The project implements five related technical perspectives:

| File | Engineering perspective |
|---|---|
| Python | Project generation, configuration validation and Ansible command execution |
| JavaScript | Event-driven automation and asynchronous task evaluation |
| C++17 | Inventory and module execution engine |
| Java 17 | Enterprise automation domain model and service architecture |
| PostgreSQL | Relational inventory, configuration and execution management |

The implementations are independent. The Python implementation generates actual Ansible configuration files. The JavaScript, C++17 and Java implementations provide executable educational models of automation behavior. PostgreSQL provides persistent relational storage.

## 2. Ansible Architecture

Ansible follows a controller-managed architecture.

The control node contains the Ansible installation, inventory, playbooks and configuration. Managed nodes are the systems receiving automation operations.

```text
                    CONTROL NODE
                         |
                    Ansible Core
                         |
             +-----------+-----------+
             |           |           |
          Inventory   Playbook    Variables
             |           |
             |         Plays
             |           |
             |         Tasks
             |           |
             |         Modules
             |           |
             +-----------+
                         |
                  SSH / Connection
                         |
              +----------+----------+
              |          |          |
            Web01      Web02       DB01
              |          |          |
           Nginx       Nginx    PostgreSQL
