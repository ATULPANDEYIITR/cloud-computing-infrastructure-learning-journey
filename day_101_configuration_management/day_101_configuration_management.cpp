#include <algorithm>
#include <ctime>
#include <iomanip>
#include <iostream>
#include <map>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

using namespace std;

/*
 * Infrastructure Configuration and Governance Engine.
 *
 * C++17 implementation of:
 * - Desired-state management
 * - Resource dependency resolution
 * - Configuration reconciliation
 * - Idempotent operations
 * - Drift detection
 * - Protected infrastructure policies
 * - Approval-based execution
 * - Transactional rollback
 *
 * No external libraries required.
 */

enum class ResourceType {
    Package,
    Service,
    File,
    Setting
};

enum class ServiceState {
    Running,
    Stopped
};

enum class OperationStatus {
    Applied,
    Unchanged,
    Rejected,
    RolledBack
};

string toString(ResourceType type) {
    switch (type) {
        case ResourceType::Package: return "package";
        case ResourceType::Service: return "service";
        case ResourceType::File: return "file";
        case ResourceType::Setting: return "setting";
    }

    throw runtime_error("Unknown resource type.");
}

string toString(OperationStatus status) {
    switch (status) {
        case OperationStatus::Applied: return "APPLIED";
        case OperationStatus::Unchanged: return "UNCHANGED";
        case OperationStatus::Rejected: return "REJECTED";
        case OperationStatus::RolledBack: return "ROLLED_BACK";
    }

    throw runtime_error("Unknown operation status.");
}

struct Resource {
    string id;
    ResourceType type;
    string name;
    map<string, string> desired;
    vector<string> dependencies;
};

struct ActualResource {
    string id;
    ResourceType type;
    string name;
    map<string, string> configuration;
};

struct AuditEntry {
    string resourceId;
    OperationStatus status;
    string reason;
    size_t revision;
};

struct Policy {
    bool requirePinnedVersions = true;
    bool prohibitDirectModification = true;
    bool requireChangeApproval = true;
    bool allowServiceShutdown = false;
    size_t maximumResources = 1000;
};

struct ChangeRequest {
    string operationId;
    string requestedBy;
    bool approved = false;
    vector<Resource> resources;
};

struct OperationResult {
    OperationStatus status;
    string message;
};

class ConfigurationException : public runtime_error {
public:
    explicit ConfigurationException(const string& message)
        : runtime_error(message) {}
};

class ConfigurationEngine {
private:
    map<string, ActualResource> actualState;
    map<string, string> completedOperations;
    vector<AuditEntry> audit;
    Policy policy;
    size_t revision = 0;

    static bool isValidId(const string& id) {
        if (id.empty() || id.size() > 100) {
            return false;
        }

        return all_of(
            id.begin(),
            id.end(),
            [](unsigned char c) {
                return isalnum(c) || c == '_' || c == '-' || c == '.';
            }
        );
    }

    static string fingerprint(const vector<Resource>& resources) {
        /*
         * Deterministic serialization is required for reliable
         * idempotency comparisons.
         */
        ostringstream output;

        for (const auto& resource : resources) {
            output << resource.id << '|'
                   << toString(resource.type) << '|'
                   << resource.name << '|';

            for (const auto& [key, value] : resource.desired) {
                output << key << '=' << value << ';';
            }

            vector<string> dependencies = resource.dependencies;
            sort(dependencies.begin(), dependencies.end());

            for (const auto& dependency : dependencies) {
                output << "dep:" << dependency << ';';
            }

            output << '\n';
        }

        return output.str();
    }

    void validateResource(const Resource& resource) const {
        if (!isValidId(resource.id)) {
            throw ConfigurationException("Invalid resource ID.");
        }

        if (resource.name.empty() || resource.name.size() > 200) {
            throw ConfigurationException("Invalid resource name.");
        }

        if (resource.dependencies.size() !=
            set<string>(
                resource.dependencies.begin(),
                resource.dependencies.end()
            ).size()) {
            throw ConfigurationException("Duplicate dependencies.");
        }

        if (find(
            resource.dependencies.begin(),
            resource.dependencies.end(),
            resource.id
        ) != resource.dependencies.end()) {
            throw ConfigurationException("Self-dependency detected.");
        }

        if (resource.type == ResourceType::Package) {
            auto version = resource.desired.find("version");

            if (version == resource.desired.end() ||
                version->second.empty()) {
                throw ConfigurationException(
                    "Package version is mandatory."
                );
            }

            if (policy.requirePinnedVersions) {
                const string& value = version->second;

                size_t first = value.find('.');
                size_t second = value.find(
                    '.',
                    first == string::npos ? 0 : first + 1
                );

                if (first == string::npos ||
                    second == string::npos ||
                    first == 0 ||
                    second == first + 1 ||
                    second == value.size() - 1) {
                    throw ConfigurationException(
                        "Package requires an exact semantic version."
                    );
                }
            }
        }

        if (resource.type == ResourceType::Service) {
            auto state = resource.desired.find("state");
            auto enabled = resource.desired.find("enabled");

            if (state == resource.desired.end() ||
                enabled == resource.desired.end()) {
                throw ConfigurationException(
                    "Incomplete service configuration."
                );
            }

            if (state->second != "running" &&
                state->second != "stopped") {
                throw ConfigurationException("Invalid service state.");
            }

            if (enabled->second != "true" &&
                enabled->second != "false") {
                throw ConfigurationException(
                    "Service enabled must be true or false."
                );
            }

            if (!policy.allowServiceShutdown &&
                state->second == "stopped") {
                throw ConfigurationException(
                    "Service shutdown prohibited by policy."
                );
            }
        }

        if (resource.type == ResourceType::File) {
            auto content = resource.desired.find("content");
            auto mode = resource.desired.find("mode");

            if (content == resource.desired.end()) {
                throw ConfigurationException(
                    "File content is required."
                );
            }

            if (resource.name.empty() ||
                resource.name[0] == '/' ||
                resource.name.find("..") != string::npos) {
                throw ConfigurationException(
                    "Unsafe relative file path."
                );
            }

            if (mode != resource.desired.end()) {
                if (mode->second.size() != 4 ||
                    mode->second[0] != '0' ||
                    !all_of(
                        mode->second.begin() + 1,
                        mode->second.end(),
                        [](char c) { return c >= '0' && c <= '7'; }
                    )) {
                    throw ConfigurationException(
                        "Invalid file permission."
                    );
                }
            }
        }

        if (resource.type == ResourceType::Setting &&
            resource.desired.find("value") == resource.desired.end()) {
            throw ConfigurationException("Setting value is required.");
        }
    }

    vector<Resource> resolveDependencies(
        const vector<Resource>& resources
    ) const {
        map<string, Resource> indexed;

        for (const auto& resource : resources) {
            if (!indexed.emplace(resource.id, resource).second) {
                throw ConfigurationException(
                    "Duplicate resource identifier."
                );
            }

            validateResource(resource);
        }

        if (indexed.size() > policy.maximumResources) {
            throw ConfigurationException("Resource limit exceeded.");
        }

        vector<Resource> ordered;
        set<string> visited;
        set<string> active;

        function<void(const string&)> visit = [&](const string& id) {
            if (active.count(id)) {
                throw ConfigurationException(
                    "Dependency cycle detected: " + id
                );
            }

            if (visited.count(id)) {
                return;
            }

            auto it = indexed.find(id);

            if (it == indexed.end()) {
                throw ConfigurationException(
                    "Missing dependency: " + id
                );
            }

            active.insert(id);

            vector<string> dependencies = it->second.dependencies;
            sort(dependencies.begin(), dependencies.end());

            for (const auto& dependency : dependencies) {
                if (!indexed.count(dependency)) {
                    throw ConfigurationException(
                        "Unknown dependency: " + dependency
                    );
                }

                visit(dependency);
            }

            active.erase(id);
            visited.insert(id);
            ordered.push_back(it->second);
        };

        for (const auto& [id, resource] : indexed) {
            visit(id);
        }

        return ordered;
    }

    OperationResult reconcile(const Resource& resource) {
        auto current = actualState.find(resource.id);

        if (current != actualState.end() &&
            current->second.type == resource.type &&
            current->second.name == resource.name &&
            current->second.configuration == resource.desired) {
            return {
                OperationStatus::Unchanged,
                "Desired state already satisfied."
            };
        }

        actualState[resource.id] = ActualResource{
            resource.id,
            resource.type,
            resource.name,
            resource.desired
        };

        ++revision;

        audit.push_back({
            resource.id,
            OperationStatus::Applied,
            "Actual state reconciled with desired state.",
            revision
        });

        return {
            OperationStatus::Applied,
            "Configuration applied."
        };
    }

public:
    explicit ConfigurationEngine(Policy configuredPolicy = {})
        : policy(configuredPolicy) {}

    vector<OperationResult> apply(const ChangeRequest& request) {
        if (request.operationId.empty() ||
            request.operationId.size() > 200) {
            throw ConfigurationException("Invalid operation identifier.");
        }

        if (request.requestedBy.empty()) {
            throw ConfigurationException("Requester identity required.");
        }

        if (policy.requireChangeApproval && !request.approved) {
            throw ConfigurationException(
                "Change request has not been approved."
            );
        }

        vector<Resource> ordered =
            resolveDependencies(request.resources);

        string requestFingerprint = fingerprint(ordered);

        auto previousOperation =
            completedOperations.find(request.operationId);

        if (previousOperation != completedOperations.end()) {
            if (previousOperation->second != requestFingerprint) {
                throw ConfigurationException(
                    "Idempotency key conflict."
                );
            }

            return vector<OperationResult>(
                ordered.size(),
                {
                    OperationStatus::Unchanged,
                    "Previously completed operation."
                }
            );
        }

        // Snapshot provides transaction-like recovery for this simulator.
        auto stateSnapshot = actualState;
        auto auditSnapshot = audit;
        size_t revisionSnapshot = revision;

        vector<OperationResult> results;

        try {
            for (const auto& resource : ordered) {
                for (const auto& dependency : resource.dependencies) {
                    if (!actualState.count(dependency)) {
                        throw ConfigurationException(
                            "Dependency is not configured: " + dependency
                        );
                    }
                }

                results.push_back(reconcile(resource));
            }

            completedOperations.emplace(
                request.operationId,
                requestFingerprint
            );

            return results;

        } catch (...) {
            actualState = move(stateSnapshot);
            audit = move(auditSnapshot);
            revision = revisionSnapshot;

            throw ConfigurationException(
                "Configuration operation rolled back."
            );
        }
    }

    vector<string> detectDrift(
        const vector<Resource>& desiredResources
    ) const {
        vector<string> drift;

        for (const auto& resource : desiredResources) {
            auto current = actualState.find(resource.id);

            if (current == actualState.end()) {
                drift.push_back(resource.id + ": missing");
                continue;
            }

            const auto& actual = current->second;

            if (actual.type != resource.type ||
                actual.name != resource.name ||
                actual.configuration != resource.desired) {
                drift.push_back(resource.id + ": configuration mismatch");
            }
        }

        return drift;
    }

    bool rollbackLastResourceChange() {
        if (audit.empty()) {
            return false;
        }

        const string resourceId = audit.back().resourceId;

        // This simulator restores an existing resource only when
        // the prior state is available in its transaction snapshot.
        // Historical snapshots are not retained between transactions.
        // Therefore this operation is intentionally rejected rather
        // than pretending to perform a safe rollback.
        (void)resourceId;

        return false;
    }

    void printReport() const {
        cout << "\nCONFIGURATION MANAGEMENT REPORT\n";
        cout << "Revision: " << revision << '\n';
        cout << "Managed resources: " << actualState.size() << '\n';
        cout << "Audit entries: " << audit.size() << '\n';

        cout << "\nRESOURCE STATES\n";

        for (const auto& [id, resource] : actualState) {
            cout << id
                 << " | "
                 << toString(resource.type)
                 << " | "
                 << resource.name
                 << '\n';
        }

        cout << "\nAUDIT LOG\n";

        for (const auto& entry : audit) {
            cout << entry.revision
                 << " | "
                 << entry.resourceId
                 << " | "
                 << toString(entry.status)
                 << " | "
                 << entry.reason
                 << '\n';
        }
    }
};

vector<Resource> buildInfrastructure() {
    return {
        {
            "nginx_package",
            ResourceType::Package,
            "nginx",
            {{"version", "1.26.2"}},
            {}
        },
        {
            "nginx_configuration",
            ResourceType::File,
            "nginx.conf",
            {
                {"content", "worker_processes auto;"},
                {"mode", "0644"}
            },
            {"nginx_package"}
        },
        {
            "nginx_service",
            ResourceType::Service,
            "nginx",
            {
                {"state", "running"},
                {"enabled", "true"}
            },
            {"nginx_package", "nginx_configuration"}
        },
        {
            "application_port",
            ResourceType::Setting,
            "application.port",
            {{"value", "8080"}},
            {}
        }
    };
}

void runTests() {
    Policy policy;
    policy.requireChangeApproval = true;

    ConfigurationEngine engine(policy);

    ChangeRequest request{
        "deployment-001",
        "release-engineer",
        true,
        buildInfrastructure()
    };

    auto first = engine.apply(request);

    if (first.size() != 4) {
        throw runtime_error("Unexpected result count.");
    }

    auto second = engine.apply(request);

    if (second.size() != 4 ||
        second.front().status != OperationStatus::Unchanged) {
        throw runtime_error("Idempotency test failed.");
    }

    if (!engine.detectDrift(request.resources).empty()) {
        throw runtime_error("Unexpected configuration drift.");
    }

    ChangeRequest rejected{
        "deployment-002",
        "release-engineer",
        false,
        buildInfrastructure()
    };

    try {
        engine.apply(rejected);
        throw runtime_error("Approval enforcement failed.");
    } catch (const ConfigurationException&) {
        // Expected policy rejection.
    }

    ChangeRequest conflict{
        "deployment-001",
        "release-engineer",
        true,
        {
            {
                "different_setting",
                ResourceType::Setting,
                "different",
                {{"value", "9000"}},
                {}
            }
        }
    };

    try {
        engine.apply(conflict);
        throw runtime_error("Idempotency conflict was not detected.");
    } catch (const ConfigurationException&) {
        // Expected idempotency conflict.
    }

    cout << "All C++17 configuration tests passed.\n";
    engine.printReport();
}

int main() {
    try {
        runTests();
        return 0;
    } catch (const exception& error) {
        cerr << "Fatal error: " << error.what() << '\n';
        return 1;
    }
}
