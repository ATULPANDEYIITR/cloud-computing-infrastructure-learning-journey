#include <algorithm>
#include <cstdint>
#include <iostream>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>
#include <optional>
#include <sstream>

using namespace std;

enum class AccessMode {
    RWO,
    ROX,
    RWX,
    RWOP
};

enum class VolumePhase {
    Available,
    Bound,
    Released
};

enum class ClaimPhase {
    Pending,
    Bound,
    Lost
};

enum class ReclaimPolicy {
    Retain,
    Delete
};

enum class BindingMode {
    Immediate,
    WaitForFirstConsumer
};

enum class CheckState {
    Pending,
    Passed,
    Failed
};

string toString(VolumePhase phase) {
    switch (phase) {
        case VolumePhase::Available: return "Available";
        case VolumePhase::Bound: return "Bound";
        case VolumePhase::Released: return "Released";
    }
    return "Unknown";
}

string toString(ClaimPhase phase) {
    switch (phase) {
        case ClaimPhase::Pending: return "Pending";
        case ClaimPhase::Bound: return "Bound";
        case ClaimPhase::Lost: return "Lost";
    }
    return "Unknown";
}

struct StorageClass {
    string name;
    string provisioner;
    ReclaimPolicy reclaimPolicy;
    BindingMode bindingMode;
    bool allowExpansion;
};

struct PersistentVolume {
    string name;
    int capacityGi;
    set<AccessMode> accessModes;
    string storageClass;
    ReclaimPolicy reclaimPolicy;
    VolumePhase phase = VolumePhase::Available;
    optional<string> claimRef;
};

struct PersistentVolumeClaim {
    string name;
    string nameSpace;
    int requestedGi;
    set<AccessMode> accessModes;
    string storageClass;
    ClaimPhase phase = ClaimPhase::Pending;
    optional<string> volumeName;

    string key() const {
        return nameSpace + "/" + name;
    }
};

struct StatusCheck {
    string name;
    CheckState state;
};

struct Review {
    string reviewer;
    bool eligible;
    bool approved;
    bool dismissed = false;
    bool stale = false;
};

struct StatefulSet {
    string name;
    string nameSpace;
    int replicas;
    int readyReplicas = 0;
    vector<string> claimNames;
    bool deleted = false;
};

struct MergeEvaluation {
    bool eligible;
    vector<string> reasons;
};

class StorageGovernanceEngine {
private:
    map<string, StorageClass> storageClasses;
    map<string, PersistentVolume> volumes;
    map<string, PersistentVolumeClaim> claims;
    map<string, StatefulSet> statefulSets;

    static void require(bool condition, const string& message) {
        if (!condition) {
            throw invalid_argument(message);
        }
    }

    bool compatible(
        const PersistentVolume& volume,
        const PersistentVolumeClaim& claim
    ) const {
        return volume.phase == VolumePhase::Available
            && volume.capacityGi >= claim.requestedGi
            && volume.storageClass == claim.storageClass
            && includes(
                volume.accessModes.begin(),
                volume.accessModes.end(),
                claim.accessModes.begin(),
                claim.accessModes.end()
            );
    }

public:
    void addStorageClass(const StorageClass& storageClass) {
        require(!storageClass.name.empty(), "Empty StorageClass name.");
        require(!storageClass.provisioner.empty(), "Missing provisioner.");

        require(
            storageClasses.find(storageClass.name) == storageClasses.end(),
            "Duplicate StorageClass."
        );

        storageClasses.emplace(storageClass.name, storageClass);
    }

    void addVolume(PersistentVolume volume) {
        require(!volume.name.empty(), "Empty PV name.");
        require(volume.capacityGi > 0, "PV capacity must be positive.");

        require(
            storageClasses.count(volume.storageClass) > 0,
            "Unknown StorageClass."
        );

        require(
            volumes.find(volume.name) == volumes.end(),
            "Duplicate PV."
        );

        volumes.emplace(volume.name, move(volume));
    }

    void bind(
        PersistentVolumeClaim& claim,
        PersistentVolume& volume
    ) {
        require(compatible(volume, claim), "Incompatible PV and PVC.");

        volume.phase = VolumePhase::Bound;
        volume.claimRef = claim.key();

        claim.phase = ClaimPhase::Bound;
        claim.volumeName = volume.name;

        cout << "BOUND " << claim.key()
             << " -> " << volume.name << '\n';
    }

    void provision(PersistentVolumeClaim& claim) {
        const auto& policy = storageClasses.at(claim.storageClass);

        require(
            policy.provisioner != "kubernetes.io/no-provisioner",
            "Static provisioning required."
        );

        string name = "dynamic-" + to_string(volumes.size() + 1);

        PersistentVolume volume{
            name,
            claim.requestedGi,
            claim.accessModes,
            claim.storageClass,
            policy.reclaimPolicy,
            VolumePhase::Available,
            nullopt
        };

        auto [iterator, inserted] =
            volumes.emplace(name, move(volume));

        require(inserted, "Provisioning name collision.");

        bind(claim, iterator->second);
    }

    void createClaim(PersistentVolumeClaim claim) {
        require(!claim.name.empty(), "Empty PVC name.");
        require(!claim.nameSpace.empty(), "Empty namespace.");
        require(claim.requestedGi > 0, "Invalid PVC capacity.");
        require(!claim.accessModes.empty(), "Missing access mode.");

        require(
            claims.find(claim.key()) == claims.end(),
            "Duplicate PVC."
        );

        if (!claim.storageClass.empty()) {
            require(
                storageClasses.count(claim.storageClass) > 0,
                "Unknown StorageClass."
            );
        }

        auto [iterator, inserted] =
            claims.emplace(claim.key(), move(claim));

        auto& storedClaim = iterator->second;

        if (storedClaim.storageClass.empty()) {
            return;
        }

        const auto& policy =
            storageClasses.at(storedClaim.storageClass);

        if (policy.bindingMode == BindingMode::WaitForFirstConsumer) {
            return;
        }

        reconcile(storedClaim.key());
    }

    void reconcile(const string& claimKey) {
        auto claimIterator = claims.find(claimKey);

        require(claimIterator != claims.end(), "PVC not found.");

        auto& claim = claimIterator->second;

        if (claim.phase == ClaimPhase::Bound) {
            return;
        }

        vector<PersistentVolume*> candidates;

        for (auto& [name, volume] : volumes) {
            if (compatible(volume, claim)) {
                candidates.push_back(&volume);
            }
        }

        sort(
            candidates.begin(),
            candidates.end(),
            [](const auto* first, const auto* second) {
                if (first->capacityGi != second->capacityGi) {
                    return first->capacityGi < second->capacityGi;
                }
                return first->name < second->name;
            }
        );

        if (!candidates.empty()) {
            bind(claim, *candidates.front());
            return;
        }

        if (claim.storageClass.empty()) {
            cout << "PENDING " << claimKey
                 << ": no matching static volume\n";
            return;
        }

        provision(claim);
    }

    void expandClaim(const string& key, int newCapacityGi) {
        require(newCapacityGi > 0, "Invalid expansion size.");

        auto iterator = claims.find(key);

        require(iterator != claims.end(), "PVC not found.");

        auto& claim = iterator->second;

        require(
            claim.phase == ClaimPhase::Bound,
            "Only bound claims can be expanded."
        );

        require(
            newCapacityGi > claim.requestedGi,
            "Expansion must increase capacity."
        );

        const auto& policy =
            storageClasses.at(claim.storageClass);

        require(policy.allowExpansion, "Expansion is disabled.");

        auto& volume = volumes.at(*claim.volumeName);

        volume.capacityGi = newCapacityGi;
        claim.requestedGi = newCapacityGi;

        cout << "EXPANDED " << key
             << " to " << newCapacityGi << "Gi\n";
    }

    void deleteClaim(const string& key) {
        auto iterator = claims.find(key);

        require(iterator != claims.end(), "PVC not found.");

        auto& claim = iterator->second;

        if (claim.phase == ClaimPhase::Bound) {
            auto volumeIterator = volumes.find(*claim.volumeName);

            if (volumeIterator != volumes.end()) {
                auto& volume = volumeIterator->second;

                volume.claimRef.reset();

                if (volume.reclaimPolicy == ReclaimPolicy::Delete) {
                    cout << "DELETED PV " << volume.name << '\n';
                    volumes.erase(volumeIterator);
                } else {
                    volume.phase = VolumePhase::Released;
                    cout << "RETAINED PV " << volume.name << '\n';
                }
            }
        }

        claims.erase(iterator);
    }

    void createStatefulSet(
        const string& name,
        const string& nameSpace,
        int replicas,
        int requestedGi,
        const string& storageClass
    ) {
        require(replicas >= 0 && replicas <= 1000, "Invalid replicas.");

        string key = nameSpace + "/" + name;

        require(
            statefulSets.find(key) == statefulSets.end(),
            "Duplicate StatefulSet."
        );

        StatefulSet statefulSet{
            name,
            nameSpace,
            replicas
        };

        for (int ordinal = 0; ordinal < replicas; ++ordinal) {
            PersistentVolumeClaim claim{
                name + "-" + to_string(ordinal),
                nameSpace,
                requestedGi,
                {AccessMode::RWO},
                storageClass
            };

            string claimKey = claim.key();

            createClaim(move(claim));
            reconcile(claimKey);

            auto& storedClaim = claims.at(claimKey);

            statefulSet.claimNames.push_back(claimKey);

            if (storedClaim.phase != ClaimPhase::Bound) {
                statefulSets.emplace(key, move(statefulSet));
                return;
            }

            ++statefulSet.readyReplicas;
        }

        statefulSets.emplace(key, move(statefulSet));

        cout << "STATEFULSET READY " << key
             << " replicas="
             << statefulSets.at(key).readyReplicas << '\n';
    }

    void deleteStatefulSet(const string& key) {
        auto iterator = statefulSets.find(key);

        require(iterator != statefulSets.end(), "StatefulSet not found.");

        iterator->second.deleted = true;

        // PVCs are intentionally retained.
        cout << "STATEFULSET DELETED " << key
             << "; PVCs retained\n";

        statefulSets.erase(iterator);
    }

    MergeEvaluation evaluateRepositoryMerge(
        int requiredApprovals,
        int requiredReviews,
        const vector<Review>& reviews,
        const vector<StatusCheck>& checks,
        bool conversationsResolved,
        bool sourceBranchUpToDate,
        bool protectedBranch,
        bool directPush,
        bool forcePush,
        bool deletion,
        bool linearHistory
    ) const {
        MergeEvaluation result{true, {}};

        auto reject = [&](const string& reason) {
            result.eligible = false;
            result.reasons.push_back(reason);
        };

        if (requiredApprovals < 0 || requiredReviews < 0) {
            throw invalid_argument("Invalid review requirements.");
        }

        if (protectedBranch && directPush) {
            reject("Direct pushes are prohibited.");
        }

        if (protectedBranch && forcePush) {
            reject("Force pushes are prohibited.");
        }

        if (protectedBranch && deletion) {
            reject("Protected branch deletion is prohibited.");
        }

        if (protectedBranch && !linearHistory) {
            reject("Linear history requirement failed.");
        }

        if (!conversationsResolved) {
            reject("Unresolved conversations.");
        }

        if (!sourceBranchUpToDate) {
            reject("Source branch is outdated.");
        }

        int approvals = 0;
        int validReviews = 0;

        set<string> reviewers;

        for (const auto& review : reviews) {
            if (!review.eligible || review.dismissed || review.stale) {
                continue;
            }

            if (!reviewers.insert(review.reviewer).second) {
                continue;
            }

            ++validReviews;

            if (review.approved) {
                ++approvals;
            }
        }

        if (validReviews < requiredReviews) {
            reject("Required review count not reached.");
        }

        if (approvals < requiredApprovals) {
            reject("Required approvals not reached.");
        }

        for (const auto& check : checks) {
            if (check.state != CheckState::Passed) {
                reject("Status check not passed: " + check.name);
            }
        }

        return result;
    }

    void report() const {
        cout << "\nPERSISTENT VOLUMES\n";

        for (const auto& [name, volume] : volumes) {
            cout << name
                 << " capacity=" << volume.capacityGi << "Gi"
                 << " phase=" << toString(volume.phase)
                 << '\n';
        }

        cout << "\nPERSISTENT VOLUME CLAIMS\n";

        for (const auto& [key, claim] : claims) {
            cout << key
                 << " requested=" << claim.requestedGi << "Gi"
                 << " phase=" << toString(claim.phase)
                 << '\n';
        }
    }
};

int main() {
    try {
        StorageGovernanceEngine engine;

        engine.addStorageClass({
            "fast-ssd",
            "example.csi.storage.k8s.io",
            ReclaimPolicy::Delete,
            BindingMode::Immediate,
            true
        });

        engine.addStorageClass({
            "retained-storage",
            "example.csi.storage.k8s.io",
            ReclaimPolicy::Retain,
            BindingMode::WaitForFirstConsumer,
            true
        });

        engine.addVolume({
            "static-pv-01",
            200,
            {AccessMode::RWO},
            "fast-ssd",
            ReclaimPolicy::Retain
        });

        engine.createClaim({
            "backup",
            "production",
            100,
            {AccessMode::RWO},
            "fast-ssd"
        });

        engine.createStatefulSet(
            "postgres",
            "production",
            3,
            50,
            "fast-ssd"
        );

        engine.expandClaim(
            "production/postgres-0",
            100
        );

        engine.deleteStatefulSet("production/postgres");

        engine.deleteClaim("production/backup");

        vector<Review> reviews = {
            {"reviewer-a", true, true},
            {"reviewer-b", true, true},
            {"reviewer-c", true, false},
            {"reviewer-d", false, true}
        };

        vector<StatusCheck> checks = {
            {"unit-tests", CheckState::Passed},
            {"security-scan", CheckState::Passed},
            {"integration-tests", CheckState::Passed}
        };

        auto result = engine.evaluateRepositoryMerge(
            2,
            2,
            reviews,
            checks,
            true,
            true,
            true,
            false,
            false,
            false,
            true
        );

        cout << "\nINDEPENDENT POLICY ENGINE TEST\n";
        cout << "Merge eligible: "
             << (result.eligible ? "YES" : "NO") << '\n';

        for (const auto& reason : result.reasons) {
            cout << "Rejected: " << reason << '\n';
        }

        engine.report();

        return 0;

    } catch (const exception& error) {
        cerr << "Storage engine failure: "
             << error.what() << '\n';

        return 1;
    }
}
