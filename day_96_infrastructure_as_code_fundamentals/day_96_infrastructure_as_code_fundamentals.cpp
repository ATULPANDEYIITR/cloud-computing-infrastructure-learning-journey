#include <algorithm>
#include <cctype>
#include <functional>
#include <iostream>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

/*
 * Infrastructure as Code Fundamentals
 *
 * C++17 infrastructure governance and merge-free deployment engine.
 *
 * Implements:
 * - Declarative resource specifications
 * - Imperative provisioning operations
 * - Desired-versus-actual state comparison
 * - Dependency validation
 * - Infrastructure drift detection
 * - Policy enforcement
 * - Change planning
 * - Approval-controlled execution
 * - Rollback on failure
 *
 * No external libraries required.
 */

using namespace std;


// ============================================================
// 1. DOMAIN MODEL
// ============================================================

enum class ResourceType {
    Network,
    Server,
    Database,
    Storage
};

enum class Operation {
    Create,
    Update,
    Delete,
    NoChange
};

enum class Environment {
    Development,
    Staging,
    Production
};


string toString(ResourceType type) {
    switch (type) {
        case ResourceType::Network: return "NETWORK";
        case ResourceType::Server: return "SERVER";
        case ResourceType::Database: return "DATABASE";
        case ResourceType::Storage: return "STORAGE";
    }

    throw logic_error("Unknown resource type.");
}


string toString(Operation operation) {
    switch (operation) {
        case Operation::Create: return "CREATE";
        case Operation::Update: return "UPDATE";
        case Operation::Delete: return "DELETE";
        case Operation::NoChange: return "NO_CHANGE";
    }

    throw logic_error("Unknown operation.");
}


struct Resource {
    string id;
    ResourceType type;
    map<string, string> properties;

    bool operator==(const Resource& other) const {
        return id == other.id &&
               type == other.type &&
               properties == other.properties;
    }
};


struct Change {
    string resourceId;
    Operation operation;
    bool hasBefore;
    bool hasAfter;
};


// ============================================================
// 2. VALIDATION
// ============================================================

class ValidationException : public runtime_error {
public:
    explicit ValidationException(const string& message)
        : runtime_error(message) {}
};


class ExecutionException : public runtime_error {
public:
    explicit ExecutionException(const string& message)
        : runtime_error(message) {}
};


bool validIdentifier(const string& id) {

    if (id.size() < 3 || id.size() > 40) {
        return false;
    }

    if (!islower(static_cast<unsigned char>(id[0]))) {
        return false;
    }

    for (unsigned char character : id) {

        if (
            !islower(character) &&
            !isdigit(character) &&
            character != '_' &&
            character != '-'
        ) {
            return false;
        }
    }

    return true;
}


int integerProperty(
    const Resource& resource,
    const string& key
) {

    auto iterator = resource.properties.find(key);

    if (iterator == resource.properties.end()) {
        throw ValidationException(
            "Missing property: " + key
        );
    }

    try {
        size_t position = 0;

        int value = stoi(iterator->second, &position);

        if (position != iterator->second.size()) {
            throw ValidationException("Invalid integer property.");
        }

        return value;

    } catch (const invalid_argument&) {
        throw ValidationException("Invalid integer property.");
    } catch (const out_of_range&) {
        throw ValidationException("Integer property out of range.");
    }
}


// ============================================================
// 3. DECLARATIVE CONFIGURATION
// ============================================================

class Configuration {

private:
    string version;
    Environment environment;
    vector<Resource> resources;

public:

    Configuration(
        string versionValue,
        Environment environmentValue,
        vector<Resource> resourceValues
    )
        : version(move(versionValue)),
          environment(environmentValue),
          resources(move(resourceValues)) {}

    const vector<Resource>& getResources() const {
        return resources;
    }

    const string& getVersion() const {
        return version;
    }

    void validate() const {

        if (
            version.empty() ||
            count(version.begin(), version.end(), '.') != 2
        ) {
            throw ValidationException(
                "Version must have three numeric components."
            );
        }

        set<string> identifiers;

        for (const auto& resource : resources) {

            if (!validIdentifier(resource.id)) {
                throw ValidationException(
                    "Invalid resource identifier: " + resource.id
                );
            }

            if (!identifiers.insert(resource.id).second) {
                throw ValidationException(
                    "Duplicate resource identifier."
                );
            }

            if (resource.type == ResourceType::Server) {

                int cpu = integerProperty(resource, "cpu");
                int memory = integerProperty(resource, "memory_gb");

                if (cpu < 1 || cpu > 128) {
                    throw ValidationException("Invalid server CPU.");
                }

                if (memory < 1 || memory > 2048) {
                    throw ValidationException("Invalid server memory.");
                }

                if (!resource.properties.count("network_id")) {
                    throw ValidationException(
                        "Server network dependency missing."
                    );
                }
            }

            if (
                resource.type == ResourceType::Database ||
                resource.type == ResourceType::Storage
            ) {

                auto access = resource.properties.find("public_access");

                if (
                    access != resource.properties.end() &&
                    access->second == "true"
                ) {
                    throw ValidationException(
                        "Public database or storage is prohibited."
                    );
                }
            }

            if (resource.type == ResourceType::Storage) {

                auto encryption = resource.properties.find("encryption");

                if (
                    encryption == resource.properties.end() ||
                    encryption->second != "true"
                ) {
                    throw ValidationException(
                        "Storage encryption is mandatory."
                    );
                }
            }
        }

        // Referential integrity for server-to-network dependencies.
        for (const auto& resource : resources) {

            if (resource.type != ResourceType::Server) {
                continue;
            }

            const string networkId =
                resource.properties.at("network_id");

            auto network = find_if(
                resources.begin(),
                resources.end(),
                [&](const Resource& candidate) {
                    return candidate.id == networkId &&
                           candidate.type == ResourceType::Network;
                }
            );

            if (network == resources.end()) {
                throw ValidationException(
                    "Referenced network does not exist."
                );
            }
        }
    }
};


// ============================================================
// 4. ACTUAL INFRASTRUCTURE STATE
// ============================================================

class InfrastructureState {

private:
    map<string, Resource> resources;

public:

    const map<string, Resource>& all() const {
        return resources;
    }

    bool exists(const string& id) const {
        return resources.count(id) > 0;
    }

    void create(const Resource& resource) {

        if (exists(resource.id)) {
            throw ExecutionException(
                "Resource already exists: " + resource.id
            );
        }

        resources.emplace(resource.id, resource);
    }

    void update(const Resource& resource) {

        if (!exists(resource.id)) {
            throw ExecutionException(
                "Cannot update missing resource."
            );
        }

        resources.at(resource.id) = resource;
    }

    void remove(const string& id) {

        if (!exists(id)) {
            throw ExecutionException(
                "Cannot delete missing resource."
            );
        }

        resources.erase(id);
    }

    void replace(
        const map<string, Resource>& replacement
    ) {
        resources = replacement;
    }

    void print() const {

        for (const auto& [id, resource] : resources) {
            cout << id << " ["
                 << toString(resource.type)
                 << "] ";

            for (const auto& [key, value] : resource.properties) {
                cout << key << "=" << value << " ";
            }

            cout << '\n';
        }
    }
};


// ============================================================
// 5. PLANNING ENGINE
// ============================================================

class PlanningEngine {

public:

    static vector<Change> createPlan(
        const Configuration& configuration,
        const InfrastructureState& actual
    ) {

        configuration.validate();

        map<string, Resource> desired;

        for (const auto& resource : configuration.getResources()) {
            desired.emplace(resource.id, resource);
        }

        vector<Change> changes;

        for (const auto& [id, resource] : desired) {

            auto current = actual.all().find(id);

            if (current == actual.all().end()) {

                changes.push_back({
                    id,
                    Operation::Create,
                    false,
                    true
                });

            } else if (!(current->second == resource)) {

                changes.push_back({
                    id,
                    Operation::Update,
                    true,
                    true
                });

            } else {

                changes.push_back({
                    id,
                    Operation::NoChange,
                    true,
                    true
                });
            }
        }

        for (const auto& [id, resource] : actual.all()) {

            if (!desired.count(id)) {

                changes.push_back({
                    id,
                    Operation::Delete,
                    true,
                    false
                });
            }
        }

        return changes;
    }
};


// ============================================================
// 6. GOVERNANCE POLICIES
// ============================================================

class GovernancePolicy {

private:
    bool productionApprovalRequired;
    bool deletionApprovalRequired;

public:

    GovernancePolicy(
        bool productionApproval = true,
        bool deletionApproval = true
    )
        : productionApprovalRequired(productionApproval),
          deletionApprovalRequired(deletionApproval) {}

    bool authorize(
        Environment environment,
        const vector<Change>& changes,
        bool approved
    ) const {

        bool hasDeletion = any_of(
            changes.begin(),
            changes.end(),
            [](const Change& change) {
                return change.operation == Operation::Delete;
            }
        );

        if (
            environment == Environment::Production &&
            productionApprovalRequired &&
            !approved
        ) {
            return false;
        }

        if (hasDeletion && deletionApprovalRequired && !approved) {
            return false;
        }

        return true;
    }
};


// ============================================================
// 7. EXECUTION ENGINE
// ============================================================

class ApplyEngine {

private:
    InfrastructureState& actual;

    bool failNextOperation = false;

public:

    explicit ApplyEngine(InfrastructureState& state)
        : actual(state) {}

    void simulateFailure() {
        failNextOperation = true;
    }

    void apply(
        const Configuration& configuration,
        const vector<Change>& changes,
        bool approved,
        const GovernancePolicy& policy
    ) {

        if (
            !policy.authorize(
                Environment::Development,
                changes,
                approved
            )
        ) {
            throw ExecutionException(
                "Governance approval denied."
            );
        }

        const auto original = actual.all();

        try {

            vector<Change> ordered = changes;

            // Deterministic execution order.
            sort(
                ordered.begin(),
                ordered.end(),
                [](const Change& left, const Change& right) {

                    auto priority = [](Operation operation) {
                        switch (operation) {
                            case Operation::Create: return 0;
                            case Operation::Update: return 1;
                            case Operation::NoChange: return 2;
                            case Operation::Delete: return 3;
                        }

                        return 4;
                    };

                    if (priority(left.operation) !=
                        priority(right.operation)) {
                        return priority(left.operation) <
                               priority(right.operation);
                    }

                    return left.resourceId < right.resourceId;
                }
            );

            for (const auto& change : ordered) {

                if (change.operation == Operation::NoChange) {
                    continue;
                }

                if (failNextOperation) {
                    failNextOperation = false;

                    throw ExecutionException(
                        "Simulated infrastructure provider failure."
                    );
                }

                if (change.operation == Operation::Create ||
                    change.operation == Operation::Update) {

                    auto resource = find_if(
                        configuration.getResources().begin(),
                        configuration.getResources().end(),
                        [&](const Resource& item) {
                            return item.id == change.resourceId;
                        }
                    );

                    if (resource == configuration.getResources().end()) {
                        throw ExecutionException(
                            "Desired resource not found."
                        );
                    }

                    if (change.operation == Operation::Create) {
                        actual.create(*resource);
                    } else {
                        actual.update(*resource);
                    }
                }

                else if (change.operation == Operation::Delete) {
                    actual.remove(change.resourceId);
                }
            }

        } catch (...) {

            // Restore original state after an execution failure.
            actual.replace(original);

            throw;
        }
    }
};


// ============================================================
// 8. REALISTIC INFRASTRUCTURE SCENARIO
// ============================================================

Configuration buildConfiguration() {

    vector<Resource> resources = {

        {
            "main-network",
            ResourceType::Network,
            {
                {"cidr", "10.0.0.0/16"},
                {"region", "ap-south-1"}
            }
        },

        {
            "application-server",
            ResourceType::Server,
            {
                {"cpu", "4"},
                {"memory_gb", "16"},
                {"network_id", "main-network"}
            }
        },

        {
            "application-database",
            ResourceType::Database,
            {
                {"engine", "postgresql"},
                {"version", "18"},
                {"public_access", "false"}
            }
        },

        {
            "application-storage",
            ResourceType::Storage,
            {
                {"capacity_gb", "500"},
                {"encryption", "true"},
                {"public_access", "false"}
            }
        }
    };

    return Configuration(
        "1.0.0",
        Environment::Development,
        move(resources)
    );
}


// ============================================================
// 9. PLAN REPORTING
// ============================================================

void printPlan(const vector<Change>& changes) {

    int createCount = 0;
    int updateCount = 0;
    int deleteCount = 0;
    int unchangedCount = 0;

    cout << "\nINFRASTRUCTURE PLAN\n";
    cout << "--------------------------------------\n";

    for (const auto& change : changes) {

        cout << toString(change.operation)
             << " " << change.resourceId << '\n';

        switch (change.operation) {
            case Operation::Create: ++createCount; break;
            case Operation::Update: ++updateCount; break;
            case Operation::Delete: ++deleteCount; break;
            case Operation::NoChange: ++unchangedCount; break;
        }
    }

    cout << "--------------------------------------\n";
    cout << "Create: " << createCount << '\n';
    cout << "Update: " << updateCount << '\n';
    cout << "Delete: " << deleteCount << '\n';
    cout << "Unchanged: " << unchangedCount << '\n';
}


// ============================================================
// 10. APPLICATION ENTRY POINT
// ============================================================

int main() {

    try {

        cout << "INFRASTRUCTURE AS CODE ENGINE\n";
        cout << "======================================\n";

        Configuration configuration = buildConfiguration();

        configuration.validate();

        InfrastructureState actual;

        GovernancePolicy policy(
            true,
            true
        );

        ApplyEngine executor(actual);

        // Initial desired-versus-actual comparison.
        auto initialPlan = PlanningEngine::createPlan(
            configuration,
            actual
        );

        printPlan(initialPlan);

        // Explicit approval permits execution.
        executor.apply(
            configuration,
            initialPlan,
            true,
            policy
        );

        cout << "\nINFRASTRUCTURE CREATED\n";
        actual.print();

        // Repeated planning should produce no changes.
        auto stablePlan = PlanningEngine::createPlan(
            configuration,
            actual
        );

        cout << "\nIDEMPOTENCY CHECK\n";
        printPlan(stablePlan);

        // Simulate infrastructure drift by updating a server.
        Resource driftedServer = configuration.getResources()[1];

        driftedServer.properties["cpu"] = "8";

        actual.update(driftedServer);

        cout << "\nDRIFT DETECTED\n";

        auto driftPlan = PlanningEngine::createPlan(
            configuration,
            actual
        );

        printPlan(driftPlan);

        executor.apply(
            configuration,
            driftPlan,
            true,
            policy
        );

        cout << "\nDRIFT CORRECTED\n";
        actual.print();

        // Demonstrate provider failure and state rollback.
        cout << "\nFAILURE HANDLING\n";

        auto beforeFailure = actual.all();

        executor.simulateFailure();

        try {

            executor.apply(
                configuration,
                driftPlan,
                true,
                policy
            );

        } catch (const ExecutionException& error) {

            cout << "Execution rejected: "
                 << error.what() << '\n';
        }

        if (actual.all() == beforeFailure) {
            cout << "Rollback verification passed.\n";
        }

        // Demonstrate policy-controlled authorization.
        GovernancePolicy strictPolicy(true, true);

        try {

            strictPolicy.authorize(
                Environment::Production,
                driftPlan,
                false
            )
            ? cout << "Authorized\n"
            : throw ExecutionException(
                "Production execution requires approval."
            );

        } catch (const ExecutionException& error) {

            cout << "Policy enforcement: "
                 << error.what() << '\n';
        }

        cout << "\nFINAL RESOURCE COUNT: "
             << actual.all().size() << '\n';

        return 0;

    } catch (const exception& error) {

        cerr << "FATAL ERROR: "
             << error.what() << '\n';

        return 1;
    }
}
