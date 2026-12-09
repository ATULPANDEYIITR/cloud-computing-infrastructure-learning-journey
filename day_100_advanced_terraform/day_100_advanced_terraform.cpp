#include <algorithm>
#include <functional>
#include <iostream>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

using namespace std;

/*
 * Advanced Terraform Governance and Execution Engine
 *
 * C++17
 *
 * Models:
 * - Dependency graphs and topological ordering
 * - Workspace-specific resource state
 * - Lifecycle policies
 * - Provisioner failures
 * - Dynamic block expansion
 * - Change planning
 * - Merge-free infrastructure deployment decisions
 * - Reverse dependency destruction
 */

enum class ResourceState {
    Planned,
    Created,
    Updated,
    Replaced,
    Destroyed,
    Failed
};

enum class Action {
    Create,
    Update,
    Replace,
    NoOp,
    Destroy
};

string toString(Action action) {
    switch (action) {
        case Action::Create: return "CREATE";
        case Action::Update: return "UPDATE";
        case Action::Replace: return "REPLACE";
        case Action::NoOp: return "NO_OP";
        case Action::Destroy: return "DESTROY";
    }

    throw runtime_error("Unknown action");
}

string toString(ResourceState state) {
    switch (state) {
        case ResourceState::Planned: return "PLANNED";
        case ResourceState::Created: return "CREATED";
        case ResourceState::Updated: return "UPDATED";
        case ResourceState::Replaced: return "REPLACED";
        case ResourceState::Destroyed: return "DESTROYED";
        case ResourceState::Failed: return "FAILED";
    }

    throw runtime_error("Unknown resource state");
}

class TerraformError : public runtime_error {
public:
    explicit TerraformError(const string& message)
        : runtime_error(message) {}
};

struct Provisioner {
    string name;
    string command;
    bool fail = false;
};

struct DynamicBlock {
    string name;
    vector<map<string, string>> entries;
    set<string> requiredFields;

    void validate() const {
        for (size_t i = 0; i < entries.size(); ++i) {
            for (const auto& required : requiredFields) {
                if (entries[i].find(required) == entries[i].end()) {
                    throw TerraformError(
                        "Missing field " + required +
                        " in dynamic block " + name +
                        " entry " + to_string(i)
                    );
                }
            }
        }
    }
};

struct Lifecycle {
    bool createBeforeDestroy = false;
    bool preventDestroy = false;
    set<string> ignoreChanges;
    set<string> replaceTriggeredBy;
};

struct Resource {
    string name;
    string type;
    map<string, string> attributes;
    set<string> dependencies;
    Lifecycle lifecycle;
    vector<Provisioner> provisioners;
    vector<DynamicBlock> dynamicBlocks;
    ResourceState state = ResourceState::Planned;
    unsigned long version = 0;

    void validate() const {
        if (name.empty() || type.empty()) {
            throw TerraformError("Resource name and type are required");
        }

        for (const auto& block : dynamicBlocks) {
            block.validate();
        }
    }
};

struct PlanItem {
    string resource;
    Action action;
    string reason;
};

class Workspace {
private:
    string name;
    map<string, Resource> resources;
    unsigned long revision = 0;

public:
    explicit Workspace(string workspaceName)
        : name(std::move(workspaceName)) {
        if (name.empty()) {
            throw TerraformError("Workspace name cannot be empty");
        }
    }

    const string& getName() const {
        return name;
    }

    unsigned long getRevision() const {
        return revision;
    }

    const map<string, Resource>& getResources() const {
        return resources;
    }

    Resource& getResource(const string& resourceName) {
        auto it = resources.find(resourceName);

        if (it == resources.end()) {
            throw TerraformError(
                "Unknown resource: " + resourceName
            );
        }

        return it->second;
    }

    void addResource(Resource resource) {
        resource.validate();

        if (resources.count(resource.name)) {
            throw TerraformError(
                "Duplicate resource: " + resource.name
            );
        }

        string key = resource.name;
        resources.emplace(key, std::move(resource));

        try {
            topologicalOrder();
        } catch (...) {
            resources.erase(key);
            throw;
        }
    }

    vector<string> topologicalOrder() const {
        map<string, int> indegree;
        map<string, vector<string>> dependents;

        for (const auto& [name, resource] : resources) {
            indegree[name] = 0;
        }

        for (const auto& [name, resource] : resources) {
            for (const auto& dependency : resource.dependencies) {
                if (!resources.count(dependency)) {
                    throw TerraformError(
                        name + " depends on missing resource " +
                        dependency
                    );
                }

                ++indegree[name];
                dependents[dependency].push_back(name);
            }
        }

        set<string> ready;

        for (const auto& [name, degree] : indegree) {
            if (degree == 0) {
                ready.insert(name);
            }
        }

        vector<string> result;

        while (!ready.empty()) {
            string current = *ready.begin();
            ready.erase(ready.begin());
            result.push_back(current);

            for (const auto& child : dependents[current]) {
                if (--indegree[child] == 0) {
                    ready.insert(child);
                }
            }
        }

        if (result.size() != resources.size()) {
            throw TerraformError("Dependency cycle detected");
        }

        return result;
    }

    vector<PlanItem> plan() const {
        vector<PlanItem> result;

        for (const auto& name : topologicalOrder()) {
            const auto& resource = resources.at(name);

            if (
                resource.state == ResourceState::Created ||
                resource.state == ResourceState::Updated ||
                resource.state == ResourceState::Replaced
            ) {
                result.push_back({
                    name,
                    Action::NoOp,
                    "Resource exists in workspace state"
                });
            } else {
                result.push_back({
                    name,
                    Action::Create,
                    "Resource is not created"
                });
            }
        }

        return result;
    }

    void apply() {
        vector<string> order = topologicalOrder();

        for (const auto& name : order) {
            Resource& resource = resources.at(name);

            if (
                resource.state == ResourceState::Created ||
                resource.state == ResourceState::Updated ||
                resource.state == ResourceState::Replaced
            ) {
                continue;
            }

            for (const auto& dependency : resource.dependencies) {
                ResourceState dependencyState =
                    resources.at(dependency).state;

                if (
                    dependencyState != ResourceState::Created &&
                    dependencyState != ResourceState::Updated &&
                    dependencyState != ResourceState::Replaced
                ) {
                    throw TerraformError(
                        "Dependency is not ready: " + dependency
                    );
                }
            }

            try {
                for (const auto& provisioner : resource.provisioners) {
                    cout << "Provisioner: "
                         << provisioner.name
                         << " for " << resource.name << '\n';

                    if (provisioner.fail) {
                        throw TerraformError(
                            "Provisioner failed: " + provisioner.name
                        );
                    }
                }

                resource.state = ResourceState::Created;
                ++resource.version;

                cout << "Created: " << resource.name << '\n';
            } catch (...) {
                resource.state = ResourceState::Failed;
                throw;
            }
        }

        ++revision;
    }

    Action evaluateUpdate(
        const string& resourceName,
        const map<string, string>& desiredAttributes
    ) {
        Resource& resource = getResource(resourceName);

        if (
            resource.state != ResourceState::Created &&
            resource.state != ResourceState::Updated &&
            resource.state != ResourceState::Replaced
        ) {
            throw TerraformError("Resource cannot be updated");
        }

        set<string> keys;

        for (const auto& [key, value] : resource.attributes) {
            keys.insert(key);
        }

        for (const auto& [key, value] : desiredAttributes) {
            keys.insert(key);
        }

        set<string> changed;

        for (const auto& key : keys) {
            auto oldIt = resource.attributes.find(key);
            auto newIt = desiredAttributes.find(key);

            string oldValue =
                oldIt == resource.attributes.end()
                    ? "<absent>"
                    : oldIt->second;

            string newValue =
                newIt == desiredAttributes.end()
                    ? "<absent>"
                    : newIt->second;

            if (oldValue != newValue) {
                changed.insert(key);
            }
        }

        set<string> effective;

        for (const auto& key : changed) {
            if (!resource.lifecycle.ignoreChanges.count(key)) {
                effective.insert(key);
            }
        }

        if (effective.empty()) {
            return Action::NoOp;
        }

        bool replacement = false;

        for (const auto& key : effective) {
            if (
                resource.lifecycle.replaceTriggeredBy.count(key)
            ) {
                replacement = true;
                break;
            }
        }

        Action action = replacement
            ? Action::Replace
            : Action::Update;

        if (
            action == Action::Replace &&
            resource.lifecycle.preventDestroy
        ) {
            throw TerraformError(
                "prevent_destroy blocks replacement of " + resourceName
            );
        }

        if (action == Action::Replace) {
            cout << (
                resource.lifecycle.createBeforeDestroy
                    ? "Replacement created before old resource destruction\n"
                    : "Old resource destroyed before replacement\n"
            );
            resource.state = ResourceState::Replaced;
        } else {
            resource.state = ResourceState::Updated;
        }

        resource.attributes = desiredAttributes;
        ++resource.version;

        return action;
    }

    void destroyResource(const string& resourceName) {
        Resource& resource = getResource(resourceName);

        if (resource.lifecycle.preventDestroy) {
            throw TerraformError(
                "prevent_destroy blocks " + resourceName
            );
        }

        for (const auto& [name, candidate] : resources) {
            if (
                candidate.dependencies.count(resourceName) &&
                candidate.state != ResourceState::Destroyed
            ) {
                throw TerraformError(
                    "Destroy dependent resource first: " + name
                );
            }
        }

        resource.state = ResourceState::Destroyed;
        ++revision;
    }

    void destroyAll() {
        vector<string> order = topologicalOrder();
        reverse(order.begin(), order.end());

        for (const auto& name : order) {
            Resource& resource = resources.at(name);

            if (resource.state == ResourceState::Destroyed) {
                continue;
            }

            if (resource.lifecycle.preventDestroy) {
                throw TerraformError(
                    "Destruction blocked for " + name
                );
            }

            resource.state = ResourceState::Destroyed;
        }

        ++revision;
    }

    void printState() const {
        cout << "\nWorkspace: " << name
             << " | Revision: " << revision << '\n';

        for (const auto& [name, resource] : resources) {
            cout << "  " << name
                 << " : " << toString(resource.state)
                 << " : version " << resource.version << '\n';
        }
    }
};

class TerraformEngine {
private:
    map<string, Workspace> workspaces;
    string activeWorkspace;

public:
    void createWorkspace(const string& name) {
        if (workspaces.count(name)) {
            throw TerraformError("Workspace already exists: " + name);
        }

        workspaces.emplace(name, Workspace(name));
    }

    void selectWorkspace(const string& name) {
        if (!workspaces.count(name)) {
            throw TerraformError("Unknown workspace: " + name);
        }

        activeWorkspace = name;
    }

    Workspace& current() {
        if (activeWorkspace.empty()) {
            throw TerraformError("No workspace selected");
        }

        return workspaces.at(activeWorkspace);
    }

    const Workspace& workspace(const string& name) const {
        auto it = workspaces.find(name);

        if (it == workspaces.end()) {
            throw TerraformError("Unknown workspace");
        }

        return it->second;
    }
};

Resource createNetwork() {
    Resource network;
    network.name = "network";
    network.type = "aws_vpc";
    network.attributes = {
        {"cidr_block", "10.0.0.0/16"}
    };
    network.lifecycle.preventDestroy = true;

    return network;
}

Resource createSubnet() {
    Resource subnet;
    subnet.name = "subnet";
    subnet.type = "aws_subnet";
    subnet.attributes = {
        {"cidr_block", "10.0.1.0/24"}
    };
    subnet.dependencies = {"network"};
    subnet.lifecycle.createBeforeDestroy = true;

    return subnet;
}

Resource createApplication() {
    Resource application;
    application.name = "application";
    application.type = "aws_instance";

    application.attributes = {
        {"instance_type", "t3.small"},
        {"ami_id", "ami-initial"},
        {"monitoring", "false"}
    };

    application.dependencies = {"subnet"};

    application.lifecycle.createBeforeDestroy = true;
    application.lifecycle.ignoreChanges = {"monitoring"};
    application.lifecycle.replaceTriggeredBy = {"ami_id"};

    application.provisioners.push_back({
        "bootstrap",
        "configure-application",
        false
    });

    DynamicBlock ingress;
    ingress.name = "ingress";
    ingress.requiredFields = {
        "from_port",
        "to_port",
        "protocol"
    };

    ingress.entries = {
        {
            {"from_port", "443"},
            {"to_port", "443"},
            {"protocol", "tcp"}
        },
        {
            {"from_port", "8080"},
            {"to_port", "8080"},
            {"protocol", "tcp"}
        }
    };

    application.dynamicBlocks.push_back(ingress);

    return application;
}

int main() {
    try {
        TerraformEngine engine;

        engine.createWorkspace("development");
        engine.createWorkspace("production");

        engine.selectWorkspace("development");

        Workspace& development = engine.current();

        development.addResource(createNetwork());
        development.addResource(createSubnet());
        development.addResource(createApplication());

        cout << "INITIAL PLAN\n";

        for (const auto& item : development.plan()) {
            cout << item.resource << " : "
                 << toString(item.action)
                 << " : " << item.reason << '\n';
        }

        cout << "\nAPPLY\n";
        development.apply();
        development.printState();

        cout << "\nLIFECYCLE UPDATE\n";

        Action action = development.evaluateUpdate(
            "application",
            {
                {"instance_type", "t3.medium"},
                {"ami_id", "ami-updated"},
                {"monitoring", "true"}
            }
        );

        cout << "Application action: "
             << toString(action) << '\n';

        cout << "\nDESTROY VALIDATION\n";

        try {
            development.destroyResource("network");
        } catch (const TerraformError& error) {
            cout << "Expected rejection: " << error.what() << '\n';
        }

        cout << "\nWORKSPACE ISOLATION\n";

        engine.selectWorkspace("production");
        cout << "Production resources: "
             << engine.current().getResources().size() << '\n';

        cout << "\nDEVELOPMENT FINAL STATE\n";
        engine.selectWorkspace("development");
        engine.current().printState();

        cout << "\nAll governance checks completed.\n";
        return 0;

    } catch (const exception& error) {
        cerr << "Terraform engine error: "
             << error.what() << '\n';

        return 1;
    }
}
