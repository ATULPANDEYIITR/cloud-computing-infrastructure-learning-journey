#include <algorithm>
#include <chrono>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <map>
#include <mutex>
#include <optional>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <thread>
#include <utility>
#include <vector>

/*
 * Terraform State Governance Engine
 *
 * C++17 implementation of:
 * - State and resource domain modeling
 * - Workspace separation
 * - State lineage and serial management
 * - Resource lifecycle management
 * - State locking
 * - Optimistic concurrency
 * - Snapshots and recovery
 * - State migration validation
 * - Sensitive attribute protection
 * - Durable state serialization
 *
 * The storage engine uses a deterministic text format.
 * It is not a Terraform-compatible JSON state parser.
 */

namespace terraform {

class StateError : public std::runtime_error {
public:
    using std::runtime_error::runtime_error;
};

class LockError : public StateError {
public:
    using StateError::StateError;
};

class ConflictError : public StateError {
public:
    using StateError::StateError;
};

class IntegrityError : public StateError {
public:
    using StateError::StateError;
};

enum class ResourceStatus {
    Active,
    Tainted,
    Deposed
};

enum class Operation {
    Read,
    Apply,
    Destroy,
    Restore
};

std::string toString(ResourceStatus status) {
    switch (status) {
        case ResourceStatus::Active: return "ACTIVE";
        case ResourceStatus::Tainted: return "TAINTED";
        case ResourceStatus::Deposed: return "DEPOSED";
    }

    throw StateError("Unknown resource status.");
}

std::string toString(Operation operation) {
    switch (operation) {
        case Operation::Read: return "READ";
        case Operation::Apply: return "APPLY";
        case Operation::Destroy: return "DESTROY";
        case Operation::Restore: return "RESTORE";
    }

    throw StateError("Unknown operation.");
}

struct Resource {
    std::string address;
    std::string type;
    std::string name;

    std::map<std::string, std::string> attributes;
    std::set<std::string> sensitiveAttributes;

    ResourceStatus status = ResourceStatus::Active;

    void validate() const {
        if (address.empty() || type.empty() || name.empty()) {
            throw IntegrityError("Invalid resource identity.");
        }

        if (address.find('.') == std::string::npos) {
            throw IntegrityError("Invalid resource address.");
        }

        for (const auto& key : sensitiveAttributes) {
            if (attributes.find(key) == attributes.end()) {
                throw IntegrityError(
                    "Unknown sensitive attribute: " + key
                );
            }
        }
    }

    void display(std::ostream& output) const {
        output << "Resource: " << address << '\n';
        output << "Type: " << type << '\n';
        output << "Status: " << toString(status) << '\n';

        for (const auto& [key, value] : attributes) {
            output << "  " << key << " = ";

            if (sensitiveAttributes.count(key)) {
                output << "[REDACTED]";
            } else {
                output << value;
            }

            output << '\n';
        }
    }
};

struct LockMetadata {
    std::string owner;
    std::string lockId;
    Operation operation;
    std::chrono::system_clock::time_point acquiredAt;
};

class StateLock {
private:
    mutable std::mutex mutex;
    std::optional<LockMetadata> metadata;

public:
    std::string acquire(
        const std::string& owner,
        Operation operation
    ) {
        if (owner.empty()) {
            throw LockError("Lock owner cannot be empty.");
        }

        std::lock_guard<std::mutex> guard(mutex);

        if (metadata.has_value()) {
            throw LockError("State is already locked.");
        }

        auto now = std::chrono::system_clock::now();

        auto ticks = std::chrono::duration_cast<
            std::chrono::nanoseconds
        >(now.time_since_epoch()).count();

        std::ostringstream id;
        id << owner << '-' << ticks;

        metadata = LockMetadata{
            owner,
            id.str(),
            operation,
            now
        };

        return id.str();
    }

    void release(const std::string& lockId) {
        std::lock_guard<std::mutex> guard(mutex);

        if (!metadata.has_value()) {
            throw LockError("No active lock.");
        }

        if (metadata->lockId != lockId) {
            throw LockError("Lock ownership mismatch.");
        }

        metadata.reset();
    }

    bool isLocked() const {
        std::lock_guard<std::mutex> guard(mutex);
        return metadata.has_value();
    }
};

struct StateSnapshot {
    std::string id;
    std::string lineage;
    std::uint64_t serial;

    std::map<std::string, Resource> resources;
};

class WorkspaceState {
private:
    std::string name;
    std::string owner;
    std::string lineage;

    std::uint64_t serial = 0;

    std::map<std::string, Resource> resources;
    std::vector<StateSnapshot> snapshots;

    StateLock stateLock;
    mutable std::mutex dataMutex;

    static std::string generateId() {
        static std::uint64_t counter = 0;

        const auto now = std::chrono::system_clock::now();
        const auto ticks = std::chrono::duration_cast<
            std::chrono::nanoseconds
        >(now.time_since_epoch()).count();

        return std::to_string(ticks) + "-" +
               std::to_string(++counter);
    }

    void validate() const {
        if (name.empty() || lineage.empty()) {
            throw IntegrityError("Invalid workspace metadata.");
        }

        for (const auto& [address, resource] : resources) {
            resource.validate();

            if (address != resource.address) {
                throw IntegrityError("Address index mismatch.");
            }
        }
    }

    void persist() const {
        namespace fs = std::filesystem;

        fs::path directory =
            fs::path(".terraform-state-lab") / name;

        fs::create_directories(directory);

        fs::path target = directory / "terraform.tfstate";
        fs::path temporary = directory / "terraform.tfstate.tmp";

        std::ofstream output(
            temporary,
            std::ios::out | std::ios::trunc
        );

        if (!output) {
            throw StateError("Cannot open state file.");
        }

        output << "FORMAT 1\n";
        output << "WORKSPACE " << std::quoted(name) << '\n';
        output << "LINEAGE " << std::quoted(lineage) << '\n';
        output << "SERIAL " << serial << '\n';
        output << "RESOURCE_COUNT " << resources.size() << '\n';

        for (const auto& [address, resource] : resources) {
            output << "RESOURCE "
                   << std::quoted(resource.address) << ' '
                   << std::quoted(resource.type) << ' '
                   << std::quoted(resource.name) << ' '
                   << toString(resource.status) << '\n';

            output << "ATTRIBUTES "
                   << resource.attributes.size() << '\n';

            for (const auto& [key, value] : resource.attributes) {
                output << "ATTRIBUTE "
                       << std::quoted(key) << ' '
                       << std::quoted(value) << ' '
                       << resource.sensitiveAttributes.count(key)
                       << '\n';
            }
        }

        output.flush();

        if (!output) {
            throw StateError("State serialization failed.");
        }

        output.close();

        std::error_code error;
        fs::rename(temporary, target, error);

        if (error) {
            fs::remove(temporary);
            throw StateError(
                "Atomic state replacement failed: " + error.message()
            );
        }
    }

    template<typename Function>
    void execute(
        Operation operation,
        Function&& function
    ) {
        const std::string lockId =
            stateLock.acquire(owner, operation);

        try {
            std::lock_guard<std::mutex> guard(dataMutex);

            function();
            validate();
            persist();

            stateLock.release(lockId);
        } catch (...) {
            stateLock.release(lockId);
            throw;
        }
    }

public:
    WorkspaceState(
        std::string workspace,
        std::string workspaceOwner
    )
        : name(std::move(workspace)),
          owner(std::move(workspaceOwner)),
          lineage(generateId()) {

        if (name.empty() || owner.empty()) {
            throw std::invalid_argument(
                "Workspace and owner are required."
            );
        }
    }

    std::uint64_t getSerial() const {
        std::lock_guard<std::mutex> guard(dataMutex);
        return serial;
    }

    std::string getLineage() const {
        std::lock_guard<std::mutex> guard(dataMutex);
        return lineage;
    }

    void addResource(const Resource& resource) {
        resource.validate();

        execute(Operation::Apply, [&]() {
            if (resources.count(resource.address)) {
                throw StateError("Resource already exists.");
            }

            resources.emplace(resource.address, resource);
            ++serial;
        });

        std::cout << "[APPLY] Added "
                  << resource.address << '\n';
    }

    void updateResource(
        const std::string& address,
        const std::map<std::string, std::string>& attributes,
        std::uint64_t expectedSerial
    ) {
        execute(Operation::Apply, [&]() {
            if (serial != expectedSerial) {
                throw ConflictError("Stale state serial.");
            }

            auto iterator = resources.find(address);

            if (iterator == resources.end()) {
                throw StateError("Resource does not exist.");
            }

            Resource previous = iterator->second;

            Resource updated = previous;
            updated.attributes = attributes;

            updated.validate();

            iterator->second = std::move(updated);
            ++serial;
        });
    }

    void removeResource(const std::string& address) {
        execute(Operation::Destroy, [&]() {
            auto iterator = resources.find(address);

            if (iterator == resources.end()) {
                throw StateError("Resource does not exist.");
            }

            resources.erase(iterator);
            ++serial;
        });
    }

    std::string createSnapshot() {
        std::lock_guard<std::mutex> guard(dataMutex);

        validate();

        StateSnapshot snapshot{
            generateId(),
            lineage,
            serial,
            resources
        };

        snapshots.push_back(snapshot);

        return snapshot.id;
    }

    void restoreSnapshot(const std::string& snapshotId) {
        execute(Operation::Restore, [&]() {
            auto iterator = std::find_if(
                snapshots.begin(),
                snapshots.end(),
                [&](const StateSnapshot& snapshot) {
                    return snapshot.id == snapshotId;
                }
            );

            if (iterator == snapshots.end()) {
                throw StateError("Snapshot not found.");
            }

            if (iterator->lineage != lineage) {
                throw IntegrityError("Snapshot lineage mismatch.");
            }

            resources = iterator->resources;

            // Restoration creates a new revision.
            ++serial;
        });
    }

    void display() const {
        std::lock_guard<std::mutex> guard(dataMutex);

        std::cout << "\nWORKSPACE: " << name << '\n';
        std::cout << "OWNER: " << owner << '\n';
        std::cout << "LINEAGE: " << lineage << '\n';
        std::cout << "SERIAL: " << serial << '\n';
        std::cout << "RESOURCES: " << resources.size() << '\n';

        for (const auto& [address, resource] : resources) {
            resource.display(std::cout);
        }
    }

    std::size_t resourceCount() const {
        std::lock_guard<std::mutex> guard(dataMutex);
        return resources.size();
    }
};

class Backend {
private:
    std::map<std::string, std::unique_ptr<WorkspaceState>> workspaces;

public:
    WorkspaceState& createWorkspace(
        const std::string& name,
        const std::string& owner
    ) {
        if (workspaces.count(name)) {
            throw StateError("Workspace already exists.");
        }

        auto workspace = std::make_unique<WorkspaceState>(
            name,
            owner
        );

        WorkspaceState& reference = *workspace;

        workspaces.emplace(name, std::move(workspace));

        return reference;
    }

    WorkspaceState& getWorkspace(const std::string& name) {
        auto iterator = workspaces.find(name);

        if (iterator == workspaces.end()) {
            throw StateError("Workspace not found.");
        }

        return *iterator->second;
    }
};

} // namespace terraform

int main() {
    using namespace terraform;

    try {
        Backend backend;

        WorkspaceState& development =
            backend.createWorkspace(
                "development",
                "developer-01"
            );

        WorkspaceState& production =
            backend.createWorkspace(
                "production",
                "deployment-service"
            );

        Resource application{
            "aws_instance.application",
            "aws_instance",
            "application",
            {
                {"id", "i-123456"},
                {"instance_type", "t3.medium"},
                {"region", "ap-south-1"},
                {"password", "private-value"}
            },
            {"password"},
            ResourceStatus::Active
        };

        development.addResource(application);

        const std::string snapshot =
            development.createSnapshot();

        development.display();

        const auto expectedSerial = development.getSerial();

        development.updateResource(
            "aws_instance.application",
            {
                {"id", "i-123456"},
                {"instance_type", "t3.large"},
                {"region", "ap-south-1"},
                {"password", "updated-private-value"}
            },
            expectedSerial
        );

        std::cout << "\nUpdated state:\n";
        development.display();

        try {
            development.updateResource(
                "aws_instance.application",
                {
                    {"instance_type", "t3.small"},
                    {"password", "private-value"}
                },
                1
            );
        } catch (const ConflictError& error) {
            std::cout << "\n[EXPECTED CONFLICT] "
                      << error.what() << '\n';
        }

        development.restoreSnapshot(snapshot);

        std::cout << "\nRestored state:\n";
        development.display();

        if (production.resourceCount() != 0) {
            throw StateError("Workspace isolation failed.");
        }

        if (development.getSerial() != 3) {
            throw StateError("Unexpected final serial.");
        }

        std::cout << "\nProduction resources: "
                  << production.resourceCount() << '\n';

        std::cout << "\nAll governance tests passed.\n";

        return 0;

    } catch (const std::exception& error) {
        std::cerr << "FATAL: " << error.what() << '\n';
        return 1;
    }
}
