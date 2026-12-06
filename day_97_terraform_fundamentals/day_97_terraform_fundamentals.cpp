#include <algorithm>
#include <cmath>
#include <iomanip>
#include <iostream>
#include <map>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

using namespace std;

enum class ResourceAction {
    Create,
    Update,
    Delete,
    NoOp
};

enum class WorkflowStage {
    New,
    Initialized,
    Validated,
    Planned,
    Applied,
    Destroyed
};

enum class ValueType {
    String,
    Number,
    Boolean
};

struct Variable {
    string name;
    ValueType type;
    string value;
    bool sensitive = false;
};

struct Provider {
    string name;
    string version;
    string region;
};

struct Resource {
    string address;
    string provider;
    map<string, string> attributes;
};

struct PlanAction {
    string address;
    ResourceAction action;
};

struct EvaluationResult {
    bool eligible;
    vector<string> errors;
    vector<string> warnings;
};

string actionName(ResourceAction action) {
    switch (action) {
        case ResourceAction::Create: return "CREATE";
        case ResourceAction::Update: return "UPDATE";
        case ResourceAction::Delete: return "DELETE";
        case ResourceAction::NoOp: return "NO_OP";
    }

    throw runtime_error("Unknown resource action");
}

string stageName(WorkflowStage stage) {
    switch (stage) {
        case WorkflowStage::New: return "NEW";
        case WorkflowStage::Initialized: return "INITIALIZED";
        case WorkflowStage::Validated: return "VALIDATED";
        case WorkflowStage::Planned: return "PLANNED";
        case WorkflowStage::Applied: return "APPLIED";
        case WorkflowStage::Destroyed: return "DESTROYED";
    }

    throw runtime_error("Unknown workflow stage");
}

class VariableValidator {
public:
    static bool validName(const string& name) {
        if (name.empty()) return false;

        auto first = name.front();

        if (!(isalpha(static_cast<unsigned char>(first))
              || first == '_')) {
            return false;
        }

        return all_of(
            name.begin() + 1,
            name.end(),
            [](unsigned char ch) {
                return isalnum(ch) || ch == '_';
            }
        );
    }

    static void validate(const Variable& variable) {
        if (!validName(variable.name)) {
            throw invalid_argument("Invalid variable name");
        }

        if (variable.value.empty()) {
            throw invalid_argument(
                "Variable value cannot be empty"
            );
        }

        if (variable.type == ValueType::Number) {
            size_t consumed = 0;

            try {
                double value = stod(variable.value, &consumed);

                if (consumed != variable.value.size()
                    || !isfinite(value)) {
                    throw invalid_argument("Invalid numeric value");
                }
            } catch (const exception&) {
                throw invalid_argument(
                    "Variable must contain a valid finite number"
                );
            }
        }

        if (variable.type == ValueType::Boolean
            && variable.value != "true"
            && variable.value != "false") {
            throw invalid_argument(
                "Boolean must be true or false"
            );
        }
    }
};

class ProviderRegistry {
private:
    map<string, Provider> providers;

public:
    void registerProvider(const Provider& provider) {
        if (provider.name.empty()
            || provider.version.empty()
            || provider.region.empty()) {
            throw invalid_argument(
                "Provider fields cannot be empty"
            );
        }

        if (providers.count(provider.name)) {
            throw invalid_argument("Duplicate provider");
        }

        providers.emplace(provider.name, provider);
    }

    bool exists(const string& name) const {
        return providers.count(name) > 0;
    }

    const Provider& get(const string& name) const {
        auto iterator = providers.find(name);

        if (iterator == providers.end()) {
            throw runtime_error("Provider not configured: " + name);
        }

        return iterator->second;
    }

    size_t size() const {
        return providers.size();
    }
};

class ResourceRegistry {
private:
    const ProviderRegistry& providers;
    map<string, Resource> resources;

public:
    explicit ResourceRegistry(
        const ProviderRegistry& providerRegistry
    ) : providers(providerRegistry) {}

    void add(const Resource& resource) {
        if (resource.address.empty()) {
            throw invalid_argument("Resource address is required");
        }

        if (!providers.exists(resource.provider)) {
            throw invalid_argument(
                "Resource provider does not exist"
            );
        }

        if (resource.attributes.empty()) {
            throw invalid_argument(
                "Resource must have attributes"
            );
        }

        if (resources.count(resource.address)) {
            throw invalid_argument("Duplicate resource address");
        }

        resources.emplace(resource.address, resource);
    }

    const map<string, Resource>& all() const {
        return resources;
    }

    size_t size() const {
        return resources.size();
    }
};

class InfrastructurePlanner {
public:
    static vector<PlanAction> calculate(
        const map<string, Resource>& current,
        const map<string, Resource>& desired
    ) {
        vector<PlanAction> actions;

        for (const auto& [address, resource] : desired) {
            auto existing = current.find(address);

            if (existing == current.end()) {
                actions.push_back({
                    address,
                    ResourceAction::Create
                });
            } else if (
                existing->second.attributes != resource.attributes
                || existing->second.provider != resource.provider
            ) {
                actions.push_back({
                    address,
                    ResourceAction::Update
                });
            } else {
                actions.push_back({
                    address,
                    ResourceAction::NoOp
                });
            }
        }

        for (const auto& [address, resource] : current) {
            if (!desired.count(address)) {
                actions.push_back({
                    address,
                    ResourceAction::Delete
                });
            }
        }

        return actions;
    }
};

class GovernanceEngine {
private:
    bool protectedBranch;
    bool allowDirectPush;
    bool allowForcePush;
    bool allowDeletion;
    bool requireLinearHistory;
    int requiredApprovals;
    set<string> requiredChecks;

public:
    GovernanceEngine(
        bool protectedBranch,
        bool allowDirectPush,
        bool allowForcePush,
        bool allowDeletion,
        bool requireLinearHistory,
        int requiredApprovals,
        set<string> requiredChecks
    )
        : protectedBranch(protectedBranch),
          allowDirectPush(allowDirectPush),
          allowForcePush(allowForcePush),
          allowDeletion(allowDeletion),
          requireLinearHistory(requireLinearHistory),
          requiredApprovals(requiredApprovals),
          requiredChecks(move(requiredChecks)) {

        if (requiredApprovals < 0) {
            throw invalid_argument(
                "Approval count cannot be negative"
            );
        }
    }

    EvaluationResult evaluate(
        int approvals,
        const map<string, bool>& checks,
        bool conversationsResolved,
        bool hasMergeConflicts,
        bool linearHistory,
        bool draft,
        bool sourceBranchExists,
        bool targetBranchExists,
        bool administratorBypass = false
    ) const {
        EvaluationResult result{true, {}, {}};

        auto reject = [&](const string& message) {
            result.eligible = false;
            result.errors.push_back(message);
        };

        if (!sourceBranchExists) {
            reject("Source branch does not exist");
        }

        if (!targetBranchExists) {
            reject("Target branch does not exist");
        }

        if (draft) {
            reject("Draft changes cannot be merged");
        }

        if (hasMergeConflicts) {
            reject("Merge conflicts must be resolved");
        }

        if (!conversationsResolved) {
            reject("Review conversations remain unresolved");
        }

        if (protectedBranch) {
            if (approvals < requiredApprovals) {
                reject("Insufficient approvals");
            }

            for (const auto& check : requiredChecks) {
                auto iterator = checks.find(check);

                if (iterator == checks.end() || !iterator->second) {
                    reject("Required check failed or missing: " + check);
                }
            }

            if (requireLinearHistory && !linearHistory) {
                reject("Linear history requirement not satisfied");
            }
        }

        if (administratorBypass && result.eligible) {
            result.warnings.push_back(
                "Administrator bypass was requested"
            );
        }

        return result;
    }

    void validateBranchOperation(
        bool directPush,
        bool forcePush,
        bool deletion
    ) const {
        if (!protectedBranch) return;

        if (directPush && !allowDirectPush) {
            throw runtime_error(
                "Direct push rejected by branch protection"
            );
        }

        if (forcePush && !allowForcePush) {
            throw runtime_error(
                "Force push rejected by branch protection"
            );
        }

        if (deletion && !allowDeletion) {
            throw runtime_error(
                "Branch deletion rejected by branch protection"
            );
        }
    }
};

class RepositoryWorkflow {
private:
    WorkflowStage stage = WorkflowStage::New;

    map<string, Resource> currentState;
    map<string, Resource> desiredState;

    vector<PlanAction> plan;
    vector<string> history;

    void transition(WorkflowStage next) {
        bool valid = false;

        switch (stage) {
            case WorkflowStage::New:
                valid = next == WorkflowStage::Initialized;
                break;

            case WorkflowStage::Initialized:
                valid = next == WorkflowStage::Validated;
                break;

            case WorkflowStage::Validated:
                valid = next == WorkflowStage::Planned;
                break;

            case WorkflowStage::Planned:
                valid = next == WorkflowStage::Applied;
                break;

            case WorkflowStage::Applied:
                valid = next == WorkflowStage::Destroyed;
                break;

            case WorkflowStage::Destroyed:
                valid = false;
                break;
        }

        if (!valid) {
            throw runtime_error("Invalid workflow transition");
        }

        stage = next;
        history.push_back(stageName(next));
    }

public:
    explicit RepositoryWorkflow(
        const map<string, Resource>& desired
    ) : desiredState(desired) {}

    void initialize() {
        transition(WorkflowStage::Initialized);
    }

    void validate() {
        if (stage != WorkflowStage::Initialized) {
            throw runtime_error("Initialization required");
        }

        for (const auto& [address, resource] : desiredState) {
            if (address.empty() || resource.provider.empty()) {
                throw runtime_error("Invalid resource definition");
            }
        }

        transition(WorkflowStage::Validated);
    }

    void createPlan() {
        if (stage != WorkflowStage::Validated) {
            throw runtime_error("Validation required");
        }

        plan = InfrastructurePlanner::calculate(
            currentState,
            desiredState
        );

        transition(WorkflowStage::Planned);
    }

    void apply() {
        if (stage != WorkflowStage::Planned) {
            throw runtime_error("A valid plan is required");
        }

        // Build replacement state before committing it.
        auto replacement = desiredState;
        currentState.swap(replacement);

        transition(WorkflowStage::Applied);
    }

    void destroy() {
        if (stage != WorkflowStage::Applied) {
            throw runtime_error("Infrastructure is not applied");
        }

        currentState.clear();
        transition(WorkflowStage::Destroyed);
    }

    void printPlan() const {
        cout << "\nInfrastructure execution plan\n";

        for (const auto& item : plan) {
            cout << "  " << actionName(item.action)
                 << " " << item.address << '\n';
        }
    }

    void printHistory() const {
        cout << "\nWorkflow history\n";

        for (const auto& item : history) {
            cout << "  " << item << '\n';
        }
    }

    size_t currentResourceCount() const {
        return currentState.size();
    }
};

int main() {
    try {
        ProviderRegistry providers;

        providers.registerProvider({
            "aws",
            "5.82.0",
            "ap-south-1"
        });

        ResourceRegistry resources(providers);

        resources.add({
            "aws_instance.application",
            "aws",
            {
                {"ami", "ami-0123456789abcdef0"},
                {"instance_type", "t3.micro"}
            }
        });

        resources.add({
            "aws_s3_bucket.application_data",
            "aws",
            {
                {"bucket", "application-data-example"},
                {"versioning", "enabled"}
            }
        });

        Variable region{
            "region",
            ValueType::String,
            "ap-south-1",
            false
        };

        Variable count{
            "instance_count",
            ValueType::Number,
            "2",
            false
        };

        Variable secret{
            "database_password",
            ValueType::String,
            "protected-value",
            true
        };

        VariableValidator::validate(region);
        VariableValidator::validate(count);
        VariableValidator::validate(secret);

        cout << "Terraform Infrastructure Configuration\n";
        cout << "Provider: " << providers.get("aws").name << '\n';
        cout << "Region: " << region.value << '\n';
        cout << "Instance count: " << count.value << '\n';
        cout << "Sensitive variable: "
             << (secret.sensitive ? "[REDACTED]" : secret.value)
             << '\n';

        RepositoryWorkflow workflow(resources.all());

        workflow.initialize();
        workflow.validate();
        workflow.createPlan();
        workflow.printPlan();

        workflow.apply();

        cout << "\nApplied resources: "
             << workflow.currentResourceCount() << '\n';

        GovernanceEngine governance(
            true,
            false,
            false,
            false,
            true,
            2,
            {"terraform_validate", "security_scan"}
        );

        map<string, bool> checks{
            {"terraform_validate", true},
            {"security_scan", true}
        };

        auto evaluation = governance.evaluate(
            2,
            checks,
            true,
            false,
            true,
            false,
            true,
            true
        );

        cout << "\nGovernance evaluation: "
             << (evaluation.eligible ? "ELIGIBLE" : "REJECTED")
             << '\n';

        for (const auto& error : evaluation.errors) {
            cout << "  ERROR: " << error << '\n';
        }

        // A failed required check prevents merge eligibility.
        checks["security_scan"] = false;

        auto failedEvaluation = governance.evaluate(
            2,
            checks,
            true,
            false,
            true,
            false,
            true,
            true
        );

        cout << "Failed-check evaluation: "
             << (failedEvaluation.eligible ? "ELIGIBLE" : "REJECTED")
             << '\n';

        governance.validateBranchOperation(
            false,
            false,
            false
        );

        workflow.printHistory();

        workflow.destroy();

        cout << "\nResources after destruction: "
             << workflow.currentResourceCount() << '\n';

        cout << "Terraform governance engine completed.\n";

        return 0;
    } catch (const exception& error) {
        cerr << "Execution failed: " << error.what() << '\n';
        return 1;
    }
}
