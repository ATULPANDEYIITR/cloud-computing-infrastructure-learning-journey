#include <algorithm>
#include <cctype>
#include <iomanip>
#include <iostream>
#include <map>
#include <optional>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

/*
 * Ansible Fundamentals: C++17 automation engine.
 *
 * Domain:
 * Inventory -> Playbook -> Tasks -> Modules -> Variables -> Execution
 *
 * Models:
 * - Multiple inventory groups and hosts
 * - Group and host variables
 * - Playbook variable precedence
 * - Module validation
 * - Idempotent package, service, file, and copy operations
 * - Check mode
 * - Task failures
 * - Handler notifications
 * - Execution reporting
 *
 * Build:
 * g++ -std=c++17 -O2 -Wall -Wextra -pedantic ansible_fundamentals.cpp -o ansible_fundamentals
 *
 * Run:
 * ./ansible_fundamentals
 * ./ansible_fundamentals --check
 * ./ansible_fundamentals --limit web01
 */

namespace ansible {

enum class TaskStatus {
    Pending,
    Changed,
    Ok,
    Failed,
    Skipped
};

enum class Module {
    Package,
    Service,
    File,
    Copy,
    Debug
};

std::string toString(TaskStatus status) {
    switch (status) {
        case TaskStatus::Pending: return "PENDING";
        case TaskStatus::Changed: return "CHANGED";
        case TaskStatus::Ok: return "OK";
        case TaskStatus::Failed: return "FAILED";
        case TaskStatus::Skipped: return "SKIPPED";
    }

    throw std::logic_error("Unknown task status");
}

std::string toString(Module module) {
    switch (module) {
        case Module::Package: return "package";
        case Module::Service: return "service";
        case Module::File: return "file";
        case Module::Copy: return "copy";
        case Module::Debug: return "debug";
    }

    throw std::logic_error("Unknown module");
}

using Variables = std::map<std::string, std::string>;

struct Host {
    std::string name;
    std::string address;
    std::string user;
    int port = 22;
    Variables variables;

    void validate() const {
        if (name.empty() || address.empty() || user.empty()) {
            throw std::invalid_argument(
                "Host name, address, and user are required"
            );
        }

        if (port < 1 || port > 65535) {
            throw std::invalid_argument("Invalid SSH port");
        }
    }
};

class Inventory {
private:
    std::map<std::string, std::vector<Host>> groups_;

public:
    void addGroup(
        const std::string& group,
        const std::vector<Host>& hosts
    ) {
        if (group.empty() || hosts.empty()) {
            throw std::invalid_argument(
                "Inventory groups must have names and hosts"
            );
        }

        if (groups_.count(group)) {
            throw std::invalid_argument(
                "Duplicate inventory group: " + group
            );
        }

        groups_[group] = hosts;
    }

    void validate() const {
        std::set<std::string> names;

        for (const auto& [group, hosts] : groups_) {
            if (group.empty() || hosts.empty()) {
                throw std::invalid_argument(
                    "Invalid inventory group"
                );
            }

            for (const auto& host : hosts) {
                host.validate();

                if (!names.insert(host.name).second) {
                    throw std::invalid_argument(
                        "Duplicate host: " + host.name
                    );
                }
            }
        }
    }

    const std::vector<Host>& getGroup(
        const std::string& group
    ) const {
        auto it = groups_.find(group);

        if (it == groups_.end()) {
            throw std::invalid_argument(
                "Unknown inventory group: " + group
            );
        }

        return it->second;
    }

    std::size_t groupCount() const {
        return groups_.size();
    }
};

class VariableResolver {
public:
    /*
     * This is a deliberately simplified precedence model.
     * Actual Ansible has additional variable sources and precedence rules.
     */
    static Variables resolve(
        const Variables& groupVars,
        const Variables& hostVars,
        const Variables& playVars,
        const Variables& extraVars
    ) {
        Variables result;

        for (const auto* layer : {
            &groupVars,
            &hostVars,
            &playVars,
            &extraVars
        }) {
            for (const auto& [key, value] : *layer) {
                result[key] = value;
            }
        }

        return result;
    }

    static std::string render(
        const std::string& input,
        const Variables& variables
    ) {
        std::string output;
        std::size_t position = 0;

        while (position < input.size()) {
            const std::size_t start = input.find(
                "{{", position
            );

            if (start == std::string::npos) {
                output += input.substr(position);
                break;
            }

            output += input.substr(position, start - position);

            const std::size_t end = input.find(
                "}}", start + 2
            );

            if (end == std::string::npos) {
                throw std::invalid_argument(
                    "Unclosed variable expression"
                );
            }

            std::string key = input.substr(
                start + 2,
                end - start - 2
            );

            key.erase(
                std::remove_if(
                    key.begin(),
                    key.end(),
                    [](unsigned char c) {
                        return std::isspace(c);
                    }
                ),
                key.end()
            );

            auto it = variables.find(key);

            if (it == variables.end()) {
                throw std::invalid_argument(
                    "Undefined variable: " + key
                );
            }

            output += it->second;
            position = end + 2;
        }

        return output;
    }
};

struct Task {
    std::string name;
    Module module;
    Variables arguments;
    std::vector<std::string> notifications;

    void validate() const {
        if (name.empty()) {
            throw std::invalid_argument(
                "Task name cannot be empty"
            );
        }

        auto has = [this](const std::string& key) {
            return arguments.count(key) != 0;
        };

        switch (module) {
            case Module::Package:
                if (!has("name") || !has("state")) {
                    throw std::invalid_argument(
                        "Package requires name and state"
                    );
                }

                if (
                    arguments.at("state") != "present" &&
                    arguments.at("state") != "absent"
                ) {
                    throw std::invalid_argument(
                        "Invalid package state"
                    );
                }
                break;

            case Module::Service:
                if (!has("name") || !has("state")) {
                    throw std::invalid_argument(
                        "Service requires name and state"
                    );
                }

                if (
                    arguments.at("state") != "started" &&
                    arguments.at("state") != "stopped"
                ) {
                    throw std::invalid_argument(
                        "Invalid service state"
                    );
                }
                break;

            case Module::File:
                if (!has("path") || !has("state")) {
                    throw std::invalid_argument(
                        "File requires path and state"
                    );
                }

                if (
                    arguments.at("path").empty() ||
                    arguments.at("path").front() != '/'
                ) {
                    throw std::invalid_argument(
                        "File path must be absolute"
                    );
                }
                break;

            case Module::Copy:
                if (!has("dest") || !has("content")) {
                    throw std::invalid_argument(
                        "Copy requires destination and content"
                    );
                }

                if (
                    arguments.at("dest").empty() ||
                    arguments.at("dest").front() != '/'
                ) {
                    throw std::invalid_argument(
                        "Copy destination must be absolute"
                    );
                }
                break;

            case Module::Debug:
                break;
        }
    }
};

struct TaskResult {
    std::string host;
    std::string task;
    TaskStatus status;
    std::string message;
};

class AutomationEngine {
private:
    Inventory inventory_;
    std::vector<Task> tasks_;
    std::vector<Task> handlers_;
    Variables groupVars_;
    Variables playVars_;
    Variables extraVars_;

    std::unordered_map<std::string, std::string> state_;
    std::vector<TaskResult> results_;

    bool checkMode_ = false;

    std::string stateKey(
        const Host& host,
        Module module,
        const std::string& resource
    ) const {
        return host.name + ":" +
               toString(module) + ":" + resource;
    }

    TaskResult execute(
        const Host& host,
        const Task& task,
        const Variables& variables
    ) {
        Variables args;

        for (const auto& [key, value] : task.arguments) {
            args[key] = VariableResolver::render(
                value,
                variables
            );
        }

        bool changed = false;
        std::string message;

        switch (task.module) {
            case Module::Package: {
                const std::string resource = args.at("name");
                const std::string key = stateKey(
                    host, Module::Package, resource
                );

                const std::string desired =
                    args.at("state") == "present"
                    ? "installed"
                    : "absent";

                const auto it = state_.find(key);

                const std::string current =
                    it == state_.end() ? "absent" : it->second;

                changed = current != desired;

                if (changed && !checkMode_) {
                    state_[key] = desired;
                }

                message = "Package state evaluated";
                break;
            }

            case Module::Service: {
                const std::string resource = args.at("name");
                const std::string key = stateKey(
                    host, Module::Service, resource
                );

                const std::string desired =
                    args.at("state");

                const auto it = state_.find(key);

                const std::string current =
                    it == state_.end() ? "stopped" : it->second;

                changed = current != desired;

                if (changed && !checkMode_) {
                    state_[key] = desired;
                }

                message = "Service state evaluated";
                break;
            }

            case Module::File: {
                const std::string resource = args.at("path");
                const std::string key = stateKey(
                    host, Module::File, resource
                );

                const std::string desired =
                    args.at("state") + ":" +
                    (args.count("mode")
                        ? args.at("mode")
                        : "0644");

                const auto it = state_.find(key);

                const std::string current =
                    it == state_.end() ? "absent" : it->second;

                changed = current != desired;

                if (changed && !checkMode_) {
                    state_[key] = desired;
                }

                message = "File state evaluated";
                break;
            }

            case Module::Copy: {
                const std::string resource = args.at("dest");
                const std::string key = stateKey(
                    host, Module::Copy, resource
                );

                const std::string desired = args.at("content");
                const auto it = state_.find(key);

                const std::string current =
                    it == state_.end() ? "" : it->second;

                changed = current != desired;

                if (changed && !checkMode_) {
                    state_[key] = desired;
                }

                message = "File content evaluated";
                break;
            }

            case Module::Debug:
                message = args.count("msg")
                    ? args.at("msg")
                    : "Debug task executed";
                break;
        }

        return {
            host.name,
            task.name,
            changed ? TaskStatus::Changed : TaskStatus::Ok,
            message
        };
    }

    Variables hostVariables(const Host& host) const {
        return VariableResolver::resolve(
            groupVars_,
            host.variables,
            playVars_,
            extraVars_
        );
    }

    void validate() const {
        inventory_.validate();

        if (tasks_.empty()) {
            throw std::invalid_argument(
                "Playbook must contain tasks"
            );
        }

        std::set<std::string> handlerNames;

        for (const auto& handler : handlers_) {
            handler.validate();

            if (!handlerNames.insert(handler.name).second) {
                throw std::invalid_argument(
                    "Duplicate handler: " + handler.name
                );
            }
        }

        for (const auto& task : tasks_) {
            task.validate();

            for (const auto& notification : task.notifications) {
                if (!handlerNames.count(notification)) {
                    throw std::invalid_argument(
                        "Unknown handler: " + notification
                    );
                }
            }
        }
    }

public:
    AutomationEngine(
        Inventory inventory,
        std::vector<Task> tasks,
        std::vector<Task> handlers,
        Variables groupVars,
        Variables playVars,
        bool checkMode
    )
        : inventory_(std::move(inventory)),
          tasks_(std::move(tasks)),
          handlers_(std::move(handlers)),
          groupVars_(std::move(groupVars)),
          playVars_(std::move(playVars)),
          checkMode_(checkMode) {
        validate();
    }

    void setExtraVars(Variables variables) {
        extraVars_ = std::move(variables);
    }

    std::vector<TaskResult> run(
        const std::string& group,
        const std::optional<std::string>& limit = std::nullopt
    ) {
        const auto& hosts = inventory_.getGroup(group);

        std::set<std::string> handlerNotifications;

        for (const auto& host : hosts) {
            if (limit && host.name != *limit) {
                continue;
            }

            const Variables variables = hostVariables(host);

            for (const auto& task : tasks_) {
                try {
                    TaskResult result = execute(
                        host,
                        task,
                        variables
                    );

                    results_.push_back(result);

                    std::cout
                        << "[" << toString(result.status) << "] "
                        << result.host << " | "
                        << result.task << " | "
                        << result.message << '\n';

                    if (result.status == TaskStatus::Changed) {
                        for (const auto& notification : task.notifications) {
                            handlerNotifications.insert(
                                host.name + ":" + notification
                            );
                        }
                    }
                } catch (const std::exception& error) {
                    results_.push_back({
                        host.name,
                        task.name,
                        TaskStatus::Failed,
                        error.what()
                    });

                    throw std::runtime_error(
                        host.name + " / " +
                        task.name + ": " + error.what()
                    );
                }
            }
        }

        for (const auto& notification : handlerNotifications) {
            const auto separator = notification.find(':');

            const std::string hostName =
                notification.substr(0, separator);

            const std::string handlerName =
                notification.substr(separator + 1);

            auto hostIt = std::find_if(
                hosts.begin(),
                hosts.end(),
                [&hostName](const Host& host) {
                    return host.name == hostName;
                }
            );

            auto handlerIt = std::find_if(
                handlers_.begin(),
                handlers_.end(),
                [&handlerName](const Task& task) {
                    return task.name == handlerName;
                }
            );

            if (
                hostIt == hosts.end() ||
                handlerIt == handlers_.end()
            ) {
                throw std::runtime_error(
                    "Handler resolution failed"
                );
            }

            TaskResult result = execute(
                *hostIt,
                *handlerIt,
                hostVariables(*hostIt)
            );

            results_.push_back(result);

            std::cout
                << "[HANDLER " << toString(result.status) << "] "
                << hostName << " | "
                << handlerName << '\n';
        }

        return results_;
    }

    void report() const {
        std::size_t changed = 0;
        std::size_t ok = 0;
        std::size_t failed = 0;

        for (const auto& result : results_) {
            switch (result.status) {
                case TaskStatus::Changed: ++changed; break;
                case TaskStatus::Ok: ++ok; break;
                case TaskStatus::Failed: ++failed; break;
                default: break;
            }
        }

        std::cout << "\nExecution report\n";
        std::cout << "----------------\n";
        std::cout << "Total: " << results_.size() << '\n';
        std::cout << "Changed: " << changed << '\n';
        std::cout << "OK: " << ok << '\n';
        std::cout << "Failed: " << failed << '\n';
        std::cout << "Check mode: "
                  << (checkMode_ ? "enabled" : "disabled")
                  << '\n';
    }
};

} // namespace ansible

int main(int argc, char* argv[]) {
    try {
        bool checkMode = false;
        std::optional<std::string> limit;

        for (int i = 1; i < argc; ++i) {
            const std::string argument = argv[i];

            if (argument == "--check") {
                checkMode = true;
            } else if (argument == "--limit") {
                if (i + 1 >= argc) {
                    throw std::invalid_argument(
                        "--limit requires a hostname"
                    );
                }

                limit = argv[++i];
            } else {
                throw std::invalid_argument(
                    "Unknown argument: " + argument
                );
            }
        }

        ansible::Inventory inventory;

        inventory.addGroup("webservers", {
            {
                "web01",
                "192.0.2.10",
                "automation",
                22,
                {{"server_role", "primary"}}
            },
            {
                "web02",
                "192.0.2.11",
                "automation",
                22,
                {{"server_role", "secondary"}}
            }
        });

        inventory.addGroup("database", {
            {
                "db01",
                "192.0.2.20",
                "automation",
                22,
                {{"server_role", "database"}}
            }
        });

        using namespace ansible;

        std::vector<Task> tasks = {
            {
                "Install Nginx",
                Module::Package,
                {
                    {"name", "{{ web_package }}"},
                    {"state", "present"}
                },
                {"Restart Nginx"}
            },
            {
                "Start Nginx",
                Module::Service,
                {
                    {"name", "{{ web_service }}"},
                    {"state", "started"}
                },
                {}
            },
            {
                "Create application directory",
                Module::File,
                {
                    {"path", "{{ application_directory }}"},
                    {"state", "directory"},
                    {"mode", "0755"}
                },
                {}
            },
            {
                "Deploy application configuration",
                Module::Copy,
                {
                    {"dest", "/opt/ansible-demo/application.conf"},
                    {
                        "content",
                        "environment={{ deployment_environment }};role={{ server_role }}"
                    }
                },
                {}
            },
            {
                "Display deployment information",
                Module::Debug,
                {
                    {"msg", "Deployment configured for {{ server_role }}"}
                },
                {}
            }
        };

        std::vector<Task> handlers = {
            {
                "Restart Nginx",
                Module::Service,
                {
                    {"name", "nginx"},
                    {"state", "started"}
                },
                {}
            }
        };

        AutomationEngine engine(
            inventory,
            tasks,
            handlers,
            {
                {"deployment_environment", "development"}
            },
            {
                {"web_package", "nginx"},
                {"web_service", "nginx"},
                {"application_directory", "/opt/ansible-demo"},
                {"deployment_environment", "production"}
            },
            checkMode
        );

        engine.setExtraVars({});

        std::cout << "Ansible Fundamentals Engine\n";
        std::cout << "Target: webservers\n";
        std::cout << "Mode: "
                  << (checkMode ? "CHECK" : "EXECUTION")
                  << "\n\n";

        engine.run("webservers", limit);
        engine.report();

        return 0;

    } catch (const std::exception& error) {
        std::cerr << "ERROR: " << error.what() << '\n';
        return 1;
    }
}
