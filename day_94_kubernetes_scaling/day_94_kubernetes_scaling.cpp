#include <algorithm>
#include <cmath>
#include <iomanip>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

/*
 * Kubernetes Cluster Governance and Scaling Engine
 *
 * C++17
 *
 * Implements:
 * - HPA replica recommendations
 * - VPA resource recommendations
 * - Cluster Autoscaler node provisioning
 * - Resource request and limit validation
 * - Pod scheduling
 * - CPU throttling and memory OOM detection
 * - Cluster capacity and merge-free reconciliation
 */

using namespace std;

class ScalingException : public runtime_error {
public:
    explicit ScalingException(const string& message)
        : runtime_error(message) {}
};

struct Resources {
    int cpu;
    int memory;

    Resources(int c, int m) : cpu(c), memory(m) {
        if (cpu < 0 || memory < 0) {
            throw ScalingException("Negative resource quantity");
        }
    }

    bool fits(const Resources& other) const {
        return cpu <= other.cpu && memory <= other.memory;
    }

    Resources operator+(const Resources& other) const {
        return Resources(cpu + other.cpu, memory + other.memory);
    }
};

enum class PodStatus {
    Pending,
    Running,
    Unschedulable,
    OOMKilled
};

string toString(PodStatus status) {
    switch (status) {
        case PodStatus::Pending: return "Pending";
        case PodStatus::Running: return "Running";
        case PodStatus::Unschedulable: return "Unschedulable";
        case PodStatus::OOMKilled: return "OOMKilled";
    }

    return "Unknown";
}

struct ResourcePolicy {
    Resources requests;
    Resources limits;

    ResourcePolicy(Resources request, Resources limit)
        : requests(request), limits(limit) {
        if (requests.cpu == 0 || requests.memory == 0) {
            throw ScalingException("Requests must be positive");
        }

        if (!requests.fits(limits)) {
            throw ScalingException("Requests exceed limits");
        }
    }
};

struct Pod {
    string id;
    ResourcePolicy policy;
    Resources usage;
    PodStatus status;

    Pod(
        string identifier,
        ResourcePolicy resourcePolicy,
        Resources actualUsage
    )
        : id(move(identifier)),
          policy(move(resourcePolicy)),
          usage(actualUsage),
          status(PodStatus::Pending) {}

    void evaluateRuntime() {
        // Memory limit violations cause OOM termination.
        if (usage.memory > policy.limits.memory) {
            status = PodStatus::OOMKilled;
        } else {
            status = PodStatus::Running;
        }
    }

    bool cpuThrottled() const {
        return usage.cpu > policy.limits.cpu;
    }
};

class HPA {
private:
    int minimum;
    int maximum;
    double cpuTarget;
    double memoryTarget;

public:
    HPA(
        int minReplicas,
        int maxReplicas,
        double cpu,
        double memory
    )
        : minimum(minReplicas),
          maximum(maxReplicas),
          cpuTarget(cpu),
          memoryTarget(memory) {

        if (minimum < 1 || maximum < minimum) {
            throw ScalingException("Invalid HPA replica boundaries");
        }

        if (cpuTarget <= 0 || cpuTarget > 100 ||
            memoryTarget <= 0 || memoryTarget > 100) {
            throw ScalingException("Invalid HPA target");
        }
    }

    int recommend(
        int current,
        double cpuUsage,
        double memoryUsage
    ) const {
        if (current < 1 ||
            cpuUsage < 0 || memoryUsage < 0 ||
            cpuUsage > 10000 || memoryUsage > 10000) {
            throw ScalingException("Invalid HPA metrics");
        }

        int cpuRecommendation = static_cast<int>(
            ceil(current * cpuUsage / cpuTarget)
        );

        int memoryRecommendation = static_cast<int>(
            ceil(current * memoryUsage / memoryTarget)
        );

        int desired = max(
            cpuRecommendation,
            memoryRecommendation
        );

        return clamp(desired, minimum, maximum);
    }
};

class VPA {
private:
    Resources minimum;
    Resources maximum;
    double safetyFactor;

public:
    VPA(
        Resources minResources,
        Resources maxResources,
        double factor
    )
        : minimum(minResources),
          maximum(maxResources),
          safetyFactor(factor) {

        if (!minimum.fits(maximum) || factor < 1.0) {
            throw ScalingException("Invalid VPA configuration");
        }
    }

    Resources recommend(const Resources& observed) const {
        int cpu = static_cast<int>(
            ceil(observed.cpu * safetyFactor)
        );

        int memory = static_cast<int>(
            ceil(observed.memory * safetyFactor)
        );

        return Resources(
            clamp(cpu, minimum.cpu, maximum.cpu),
            clamp(memory, minimum.memory, maximum.memory)
        );
    }
};

class Node {
private:
    string id;
    Resources capacity;
    Resources allocatable;
    vector<Pod> pods;

public:
    Node(
        string identifier,
        Resources total,
        Resources available
    )
        : id(move(identifier)),
          capacity(total),
          allocatable(available) {

        if (!allocatable.fits(capacity)) {
            throw ScalingException("Invalid node capacity");
        }
    }

    Resources allocated() const {
        Resources result(0, 0);

        for (const auto& pod : pods) {
            result = result + pod.policy.requests;
        }

        return result;
    }

    bool canSchedule(const Pod& pod) const {
        Resources used = allocated();

        return (
            used.cpu + pod.policy.requests.cpu
                <= allocatable.cpu &&
            used.memory + pod.policy.requests.memory
                <= allocatable.memory
        );
    }

    bool schedule(Pod pod) {
        if (!canSchedule(pod)) {
            return false;
        }

        pod.status = PodStatus::Running;
        pods.push_back(move(pod));
        return true;
    }

    bool empty() const {
        return pods.empty();
    }

    const string& getId() const {
        return id;
    }

    void report() const {
        Resources used = allocated();

        cout << id
             << " | Pods: " << pods.size()
             << " | CPU: " << used.cpu
             << "/" << allocatable.cpu << "m"
             << " | Memory: " << used.memory
             << "/" << allocatable.memory << "Mi\n";
    }
};

class ClusterAutoscaler {
private:
    int minimumNodes;
    int maximumNodes;
    Resources nodeCapacity;
    Resources nodeAllocatable;
    vector<Node> nodes;
    int nextId = 1;

public:
    ClusterAutoscaler(
        int minNodes,
        int maxNodes,
        Resources capacity,
        Resources allocatable
    )
        : minimumNodes(minNodes),
          maximumNodes(maxNodes),
          nodeCapacity(capacity),
          nodeAllocatable(allocatable) {

        if (minNodes < 1 || maxNodes < minNodes) {
            throw ScalingException("Invalid cluster boundaries");
        }

        if (!allocatable.fits(capacity)) {
            throw ScalingException("Invalid node template");
        }

        for (int i = 0; i < minimumNodes; ++i) {
            addNode();
        }
    }

    void addNode() {
        if (static_cast<int>(nodes.size()) >= maximumNodes) {
            throw ScalingException("Maximum node count reached");
        }

        nodes.emplace_back(
            "worker-" + to_string(nextId++),
            nodeCapacity,
            nodeAllocatable
        );
    }

    int schedule(Pod pod) {
        for (size_t i = 0; i < nodes.size(); ++i) {
            if (nodes[i].schedule(pod)) {
                return static_cast<int>(i);
            }
        }

        return -1;
    }

    void reconcile(vector<Pod>& pending) {
        vector<Pod> remaining;

        for (const auto& pod : pending) {
            Pod copy = pod;

            if (schedule(copy) != -1) {
                continue;
            }

            if (static_cast<int>(nodes.size()) < maximumNodes) {
                addNode();

                if (schedule(copy) != -1) {
                    continue;
                }
            }

            copy.status = PodStatus::Unschedulable;
            remaining.push_back(copy);
        }

        pending = move(remaining);
    }

    bool removeEmptyNode() {
        if (static_cast<int>(nodes.size()) <= minimumNodes) {
            return false;
        }

        auto iterator = find_if(
            nodes.begin(),
            nodes.end(),
            [](const Node& node) {
                return node.empty();
            }
        );

        if (iterator == nodes.end()) {
            return false;
        }

        nodes.erase(iterator);
        return true;
    }

    void report() const {
        cout << "\nCLUSTER STATE\n";

        for (const auto& node : nodes) {
            node.report();
        }

        cout << "Total nodes: " << nodes.size() << "\n";
    }

    size_t size() const {
        return nodes.size();
    }
};

int main() {
    try {
        cout << "KUBERNETES SCALING ENGINE\n";
        cout << "========================\n";

        // Resource quantities are represented in millicores and MiB.
        ResourcePolicy applicationPolicy(
            Resources(250, 256),
            Resources(1000, 512)
        );

        // HPA: multiple metrics use the largest replica recommendation.
        HPA hpa(2, 10, 60.0, 75.0);

        int desired = hpa.recommend(3, 90.0, 80.0);

        cout << "\n1. HPA\n";
        cout << "Current replicas: 3\n";
        cout << "Desired replicas: " << desired << "\n";

        // VPA: recommendations are bounded by administrator limits.
        VPA vpa(
            Resources(100, 128),
            Resources(2000, 4096),
            1.20
        );

        Resources recommendation = vpa.recommend(
            Resources(450, 700)
        );

        cout << "\n2. VPA\n";
        cout << "CPU recommendation: "
             << recommendation.cpu << "m\n";
        cout << "Memory recommendation: "
             << recommendation.memory << "Mi\n";

        // Cluster Autoscaler provisions workers for pending pods.
        ClusterAutoscaler cluster(
            1,
            5,
            Resources(4000, 8192),
            Resources(3500, 7168)
        );

        vector<Pod> pending;

        for (int i = 1; i <= 16; ++i) {
            pending.emplace_back(
                "api-" + to_string(i),
                applicationPolicy,
                Resources(200, 300)
            );
        }

        cout << "\n3. CLUSTER AUTOSCALER\n";

        cluster.reconcile(pending);

        cout << "Node count: " << cluster.size() << "\n";
        cout << "Unscheduled pods: " << pending.size() << "\n";

        cluster.report();

        // Runtime resource-limit enforcement.
        cout << "\n4. RESOURCE LIMITS\n";

        Pod memoryPod(
            "memory-worker",
            ResourcePolicy(
                Resources(500, 256),
                Resources(1000, 512)
            ),
            Resources(700, 768)
        );

        memoryPod.evaluateRuntime();

        cout << "Pod status: "
             << toString(memoryPod.status) << "\n";

        Pod cpuPod(
            "cpu-worker",
            ResourcePolicy(
                Resources(250, 256),
                Resources(500, 512)
            ),
            Resources(800, 300)
        );

        cout << "CPU throttling: "
             << (cpuPod.cpuThrottled() ? "Yes" : "No")
             << "\n";

        cout << "\n5. NODE SCALE-DOWN\n";

        cout << "Empty node removed: "
             << (cluster.removeEmptyNode() ? "Yes" : "No")
             << "\n";

        // Negative tests.
        cout << "\n6. VALIDATION\n";

        try {
            HPA invalid(5, 2, 60, 75);
        } catch (const ScalingException& error) {
            cout << "Expected failure: " << error.what() << "\n";
        }

        try {
            ResourcePolicy invalid(
                Resources(2000, 1024),
                Resources(1000, 512)
            );
        } catch (const ScalingException& error) {
            cout << "Expected failure: " << error.what() << "\n";
        }

        if (desired != 5 ||
            recommendation.cpu != 540 ||
            recommendation.memory != 840 ||
            memoryPod.status != PodStatus::OOMKilled) {
            throw ScalingException("Verification failed");
        }

        cout << "\nAll verification checks passed.\n";
    }
    catch (const exception& error) {
        cerr << "Fatal error: " << error.what() << "\n";
        return 1;
    }

    return 0;
}
