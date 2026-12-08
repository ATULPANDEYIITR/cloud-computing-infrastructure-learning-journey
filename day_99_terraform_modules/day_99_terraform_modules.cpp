#include <algorithm>
#include <functional>
#include <iostream>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <variant>
#include <vector>
#include <limits>
#include <iomanip>

using namespace std;

class ModuleException : public runtime_error {
public:
    explicit ModuleException(const string& message)
        : runtime_error(message) {}
};

enum class InputType {
    STRING,
    NUMBER,
    BOOLEAN,
    STRING_LIST,
    STRING_MAP
};

enum class DeploymentState {
    REGISTERED,
    VALIDATED,
    PLANNED,
    APPLIED,
    FAILED
};

using InputValue = variant<
    string,
    double,
    bool,
    vector<string>,
    map<string, string>
>;

string typeName(InputType type) {
    switch (type) {
        case InputType::STRING: return "string";
        case InputType::NUMBER: return "number";
        case InputType::BOOLEAN: return "boolean";
        case InputType::STRING_LIST: return "list";
        case InputType::STRING_MAP: return "map";
    }

    throw ModuleException("Unknown input type.");
}

struct InputDefinition {
    string name;
    InputType type;
    bool required = true;
    bool sensitive = false;
    bool hasDefault = false;
    InputValue defaultValue = string("");
    double minimum = -numeric_limits<double>::infinity();
    double maximum = numeric_limits<double>::infinity();
    set<string> allowedValues;
};

struct OutputDefinition {
    string name;
    string description;
    bool sensitive = false;
};

struct Module {
    string name;
    string version;
    string source;
    string description;

    map<string, InputDefinition> inputs;
    map<string, OutputDefinition> outputs;
    vector<string> dependencies;
    vector<string> resources;
};

struct Deployment {
    string id;
    string moduleName;
    map<string, InputValue> inputs;
    map<string, string> outputs;
    DeploymentState state = DeploymentState::REGISTERED;
};

class ModuleRegistry {
private:
    map<string, Module> modules;

    static bool validModuleName(const string& name) {
        if (name.empty() || name[0] < 'a' || name[0] > 'z') {
            return false;
        }

        return all_of(name.begin(), name.end(), [](unsigned char c) {
            return (c >= 'a' && c <= 'z') ||
                   (c >= '0' && c <= '9') ||
                   c == '_' || c == '-';
        });
    }

    static bool validVersion(const string& version) {
        int dots = 0;
        bool digit = false;

        for (char c : version) {
            if (c == '.') {
                if (!digit) return false;
                dots++;
                digit = false;
            } else if (c >= '0' && c <= '9') {
                digit = true;
            } else {
                return false;
            }
        }

        return dots == 2 && digit;
    }

public:
    void registerModule(const Module& module) {
        if (!validModuleName(module.name)) {
            throw ModuleException("Invalid module name.");
        }

        if (!validVersion(module.version)) {
            throw ModuleException("Invalid semantic version.");
        }

        if (module.source.empty()) {
            throw ModuleException("Module source is required.");
        }

        if (modules.count(module.name)) {
            throw ModuleException("Duplicate module name.");
        }

        for (const auto& [name, definition] : module.inputs) {
            if (name != definition.name) {
                throw ModuleException("Input name mismatch.");
            }
        }

        modules.emplace(module.name, module);
    }

    const Module& get(const string& name) const {
        auto it = modules.find(name);

        if (it == modules.end()) {
            throw ModuleException("Unknown module: " + name);
        }

        return it->second;
    }

    vector<string> dependencyOrder(
        const vector<string>& roots
    ) const {
        set<string> visited;
        set<string> active;
        vector<string> result;

        function<void(const string&)> visit =
            [&](const string& name) {
                if (active.count(name)) {
                    throw ModuleException(
                        "Circular dependency at: " + name
                    );
                }

                if (visited.count(name)) return;

                const Module& module = get(name);
                active.insert(name);

                vector<string> dependencies = module.dependencies;
                sort(dependencies.begin(), dependencies.end());

                for (const string& dependency : dependencies) {
                    visit(dependency);
                }

                active.erase(name);
                visited.insert(name);
                result.push_back(name);
            };

        vector<string> sortedRoots = roots;
        sort(sortedRoots.begin(), sortedRoots.end());
        sortedRoots.erase(
            unique(sortedRoots.begin(), sortedRoots.end()),
            sortedRoots.end()
        );

        for (const string& root : sortedRoots) {
            visit(root);
        }

        return result;
    }

    vector<string> names() const {
        vector<string> result;

        for (const auto& [name, module] : modules) {
            result.push_back(name);
        }

        return result;
    }
};

class ModuleValidator {
private:
    static bool matchesType(
        InputType type,
        const InputValue& value
    ) {
        switch (type) {
            case InputType::STRING:
                return holds_alternative<string>(value);

            case InputType::NUMBER:
                return holds_alternative<double>(value);

            case InputType::BOOLEAN:
                return holds_alternative<bool>(value);

            case InputType::STRING_LIST:
                return holds_alternative<vector<string>>(value);

            case InputType::STRING_MAP:
                return holds_alternative<map<string, string>>(value);
        }

        return false;
    }

public:
    static map<string, InputValue> validate(
        const Module& module,
        const map<string, InputValue>& supplied
    ) {
        for (const auto& [name, value] : supplied) {
            if (!module.inputs.count(name)) {
                throw ModuleException(
                    "Unknown input: " + name
                );
            }
        }

        map<string, InputValue> resolved = supplied;

        for (const auto& [name, definition] : module.inputs) {
            auto it = resolved.find(name);

            if (it == resolved.end()) {
                if (definition.hasDefault) {
                    resolved.emplace(name, definition.defaultValue);
                    it = resolved.find(name);
                } else if (definition.required) {
                    throw ModuleException(
                        "Missing required input: " + name
                    );
                } else {
                    continue;
                }
            }

            const InputValue& value = it->second;

            if (!matchesType(definition.type, value)) {
                throw ModuleException(
                    "Incorrect type for input: " + name
                );
            }

            if (definition.type == InputType::NUMBER) {
                double number = get<double>(value);

                if (!isfinite(number)) {
                    throw ModuleException(
                        "Non-finite numeric input: " + name
                    );
                }

                if (
                    number < definition.minimum ||
                    number > definition.maximum
                ) {
                    throw ModuleException(
                        "Numeric input outside limits: " + name
                    );
                }
            }

            if (definition.type == InputType::STRING &&
                !definition.allowedValues.empty()) {
                const string& textValue = get<string>(value);

                if (!definition.allowedValues.count(textValue)) {
                    throw ModuleException(
                        "Unsupported value for input: " + name
                    );
                }
            }
        }

        return resolved;
    }
};

class GovernanceEngine {
private:
    const ModuleRegistry& registry;
    map<string, Deployment> deployments;
    set<string> activeDeployments;

    static string stateName(DeploymentState state) {
        switch (state) {
            case DeploymentState::REGISTERED: return "REGISTERED";
            case DeploymentState::VALIDATED: return "VALIDATED";
            case DeploymentState::PLANNED: return "PLANNED";
            case DeploymentState::APPLIED: return "APPLIED";
            case DeploymentState::FAILED: return "FAILED";
        }

        return "UNKNOWN";
    }

public:
    explicit GovernanceEngine(const ModuleRegistry& registry)
        : registry(registry) {}

    void createDeployment(
        const string& id,
        const string& moduleName,
        const map<string, InputValue>& supplied
    ) {
        if (
            id.empty() ||
            id.size() > 64 ||
            !all_of(id.begin(), id.end(), [](unsigned char c) {
                return isalnum(c) || c == '-' || c == '_';
            })
        ) {
            throw ModuleException("Invalid deployment ID.");
        }

        if (deployments.count(id)) {
            throw ModuleException("Duplicate deployment ID.");
        }

        const Module& module = registry.get(moduleName);

        Deployment deployment;
        deployment.id = id;
        deployment.moduleName = moduleName;
        deployment.inputs = ModuleValidator::validate(
            module, supplied
        );
        deployment.state = DeploymentState::VALIDATED;

        deployments.emplace(id, deployment);
    }

    vector<string> plan(const string& id) {
        auto it = deployments.find(id);

        if (it == deployments.end()) {
            throw ModuleException("Deployment not found.");
        }

        Deployment& deployment = it->second;

        if (deployment.state != DeploymentState::VALIDATED) {
            throw ModuleException(
                "Deployment is not ready for planning."
            );
        }

        vector<string> order = registry.dependencyOrder({
            deployment.moduleName
        });

        deployment.state = DeploymentState::PLANNED;
        return order;
    }

    void applySimulation(const string& id) {
        auto it = deployments.find(id);

        if (it == deployments.end()) {
            throw ModuleException("Deployment not found.");
        }

        Deployment& deployment = it->second;

        if (deployment.state != DeploymentState::PLANNED) {
            throw ModuleException(
                "Only planned deployments can be applied."
            );
        }

        if (activeDeployments.count(id)) {
            throw ModuleException(
                "Deployment is already executing."
            );
        }

        activeDeployments.insert(id);

        try {
            const Module& module = registry.get(
                deployment.moduleName
            );

            map<string, string> generated;

            for (const auto& [name, definition] : module.outputs) {
                if (!definition.sensitive) {
                    generated[name] =
                        "simulated:" + id + ":" + name;
                }
            }

            deployment.outputs = move(generated);
            deployment.state = DeploymentState::APPLIED;

        } catch (...) {
            deployment.state = DeploymentState::FAILED;
            activeDeployments.erase(id);
            throw;
        }

        activeDeployments.erase(id);
    }

    void printReport(const string& id) const {
        auto it = deployments.find(id);

        if (it == deployments.end()) {
            throw ModuleException("Deployment not found.");
        }

        const Deployment& deployment = it->second;

        cout << "\nDeployment: " << deployment.id << '\n';
        cout << "Module: " << deployment.moduleName << '\n';
        cout << "State: " << stateName(deployment.state) << '\n';

        cout << "Outputs:\n";

        for (const auto& [name, value] : deployment.outputs) {
            cout << "  " << name << " = " << value << '\n';
        }
    }
};

Module createNetworkModule() {
    Module module;

    module.name = "network";
    module.version = "1.0.0";
    module.source = "./modules/network";
    module.description = "Reusable network infrastructure.";

    InputDefinition cidr;
    cidr.name = "cidr_block";
    cidr.type = InputType::STRING;

    InputDefinition environment;
    environment.name = "environment";
    environment.type = InputType::STRING;
    environment.allowedValues = {
        "development", "staging", "production"
    };

    module.inputs.emplace(cidr.name, cidr);
    module.inputs.emplace(environment.name, environment);

    module.outputs.emplace(
        "network_id",
        OutputDefinition{
            "network_id",
            "Virtual network identifier.",
            false
        }
    );

    module.resources = {
        "aws_vpc.main",
        "aws_subnet.public"
    };

    return module;
}

Module createDatabaseModule() {
    Module module;

    module.name = "database";
    module.version = "1.0.0";
    module.source = "./modules/database";
    module.description = "Reusable database infrastructure.";

    InputDefinition storage;
    storage.name = "storage_gb";
    storage.type = InputType::NUMBER;
    storage.required = false;
    storage.hasDefault = true;
    storage.defaultValue = 20.0;
    storage.minimum = 20;
    storage.maximum = 1000;

    InputDefinition password;
    password.name = "admin_password";
    password.type = InputType::STRING;
    password.sensitive = true;

    module.inputs.emplace(storage.name, storage);
    module.inputs.emplace(password.name, password);

    module.outputs.emplace(
        "database_endpoint",
        OutputDefinition{
            "database_endpoint",
            "Database connection endpoint.",
            false
        }
    );

    module.outputs.emplace(
        "database_password",
        OutputDefinition{
            "database_password",
            "Sensitive database credential.",
            true
        }
    );

    module.dependencies = {"network"};

    module.resources = {
        "aws_db_subnet_group.main",
        "aws_db_instance.main"
    };

    return module;
}

int main() {
    try {
        ModuleRegistry registry;

        registry.registerModule(createNetworkModule());
        registry.registerModule(createDatabaseModule());

        GovernanceEngine engine(registry);

        map<string, InputValue> inputs = {
            {"storage_gb", 100.0},
            {"admin_password", string("Example-Secret-123!")}
        };

        engine.createDeployment(
            "deployment-001",
            "database",
            inputs
        );

        vector<string> order = engine.plan("deployment-001");

        cout << "Module execution order:\n";

        for (const string& name : order) {
            cout << "  " << name << '\n';
        }

        engine.applySimulation("deployment-001");
        engine.printReport("deployment-001");

        cout << "\nChecking invalid configuration:\n";

        try {
            ModuleValidator::validate(
                registry.get("database"),
                {
                    {"storage_gb", 10.0},
                    {"admin_password", string("secret")}
                }
            );
        } catch (const ModuleException& error) {
            cout << "Correctly rejected: "
                 << error.what() << '\n';
        }

        return 0;

    } catch (const exception& error) {
        cerr << "ERROR: " << error.what() << '\n';
        return 1;
    }
}
