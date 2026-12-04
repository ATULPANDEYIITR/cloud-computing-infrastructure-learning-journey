#include <algorithm>
#include <cmath>
#include <iostream>
#include <map>
#include <memory>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

/*
 * Kubernetes Governance and Workload Management Engine
 *
 * C++17 implementation of:
 * - Deployment reconciliation
 * - Resource validation
 * - Service discovery
 * - Persistent volume claims
 * - Secret metadata
 * - Ingress routing
 * - Horizontal scaling
 * - Pod recovery
 *
 * Compile:
 * g++ -std=c++17 -O2 -Wall -Wextra -pedantic kubernetes.cpp -o kubernetes
 */

class KubernetesException : public std::runtime_error {
public:
    explicit KubernetesException(const std::string& message)
        : std::runtime_error(message) {}
};

enum class PodPhase {
    Pending,
    Running,
    Failed,
    Terminated
};

enum class AccessMode {
    ReadWriteOnce,
    ReadOnlyMany,
    ReadWriteMany
};

struct ResourceRequirements {
    int cpuRequest;
    int memoryRequest;
    int cpuLimit;
    int memoryLimit;

    void validate() const {
        if (cpuRequest <= 0 || memoryRequest <= 0 ||
            cpuLimit <= 0 || memoryLimit <= 0) {
            throw KubernetesException("Resources must be positive.");
        }

        if (cpuRequest > cpuLimit) {
            throw KubernetesException("CPU request exceeds limit.");
        }

        if (memoryRequest > memoryLimit) {
            throw KubernetesException("Memory request exceeds limit.");
        }
    }
};

struct ContainerSpec {
    std::string name;
    std::string image;
    int port;
    ResourceRequirements resources;

    void validate() const {
        if (name.empty() || image.empty()) {
            throw KubernetesException("Container name and image are required.");
        }

        if (port < 1 || port > 65535) {
            throw KubernetesException("Invalid container port.");
        }

        resources.validate();
    }
};

struct Pod {
    std::string name;
    PodPhase phase;
    bool ready;
    int restarts;
    int cpuUsage;

    explicit Pod(std::string podName)
        : name(std::move(podName)),
          phase(PodPhase::Pending),
          ready(false),
          restarts(0),
          cpuUsage(0) {}

    void start() {
        phase = PodPhase::Running;
        ready = true;
    }

    void fail() {
        phase = PodPhase::Failed;
        ready = false;
        ++restarts;
    }

    bool healthy() const {
        return phase == PodPhase::Running && ready;
    }
};

struct Service {
    std::string name;
    std::string deployment;
    int port;
    int targetPort;

    void validate() const {
        if (name.empty() || deployment.empty()) {
            throw KubernetesException("Invalid service identity.");
        }

        if (port < 1 || port > 65535 ||
            targetPort < 1 || targetPort > 65535) {
            throw KubernetesException("Invalid service port.");
        }
    }
};

struct PersistentVolumeClaim {
    std::string name;
    int capacityGi;
    AccessMode accessMode;
    std::string storageClass;

    void validate() const {
        if (name.empty() || capacityGi <= 0 || storageClass.empty()) {
            throw KubernetesException("Invalid storage claim.");
        }
    }
};

struct SecretMetadata {
    std::string name;
    std::set<std::string> keys;

    void validate() const {
        if (name.empty() || keys.empty()) {
            throw KubernetesException("Invalid secret metadata.");
        }
    }

    void display() const {
        std::cout << name << ": ";

        for (const auto& key : keys) {
            std::cout << key << "=******** ";
        }

        std::cout << '\n';
    }
};

struct IngressRule {
    std::string hostname;
    std::string path;
    std::string service;
    int servicePort;

    void validate() const {
        if (hostname.empty() || service.empty() ||
            path.empty() || path.front() != '/') {
            throw KubernetesException("Invalid ingress rule.");
        }

        if (servicePort < 1 || servicePort > 65535) {
            throw KubernetesException("Invalid ingress port.");
        }
    }
};

class Deployment {
private:
    std::string name_;
    ContainerSpec container_;
    std::vector<Pod> pods_;
    int sequence_ = 0;

    void createPod() {
        Pod pod(name_ + "-" + std::to_string(++sequence_));
        pod.start();
        pods_.push_back(std::move(pod));
    }

public:
    Deployment(
        std::string name,
        ContainerSpec container,
        int replicas
    )
        : name_(std::move(name)),
          container_(std::move(container)) {

        if (name_.empty() || replicas < 1) {
            throw KubernetesException("Invalid deployment configuration.");
        }

        container_.validate();

        for (int i = 0; i < replicas; ++i) {
            createPod();
        }
    }

    const std::string& name() const {
        return name_;
    }

    int desiredReplicas() const {
        return static_cast<int>(pods_.size());
    }

    int readyReplicas() const {
        return static_cast<int>(
            std::count_if(
                pods_.begin(),
                pods_.end(),
                [](const Pod& pod) {
                    return pod.healthy();
                }
            )
        );
    }

    void scale(int replicas) {
        if (replicas < 1) {
            throw KubernetesException("Replica count must be positive.");
        }

        while (static_cast<int>(pods_.size()) < replicas) {
            createPod();
        }

        while (static_cast<int>(pods_.size()) > replicas) {
            pods_.back().phase = PodPhase::Terminated;
            pods_.pop_back();
        }
    }

    void failPod(std::size_t index) {
        if (index >= pods_.size()) {
            throw KubernetesException("Pod index out of range.");
        }

        pods_[index].fail();
    }

    void reconcile() {
        for (std::size_t index = 0; index < pods_.size(); ++index) {
            if (pods_[index].phase == PodPhase::Failed) {
                Pod replacement(
                    name_ + "-" + std::to_string(++sequence_)
                );

                replacement.start();
                pods_[index] = std::move(replacement);
            }
        }
    }

    std::vector<std::string> endpoints() const {
        std::vector<std::string> result;

        for (const auto& pod : pods_) {
            if (pod.healthy()) {
                result.push_back(pod.name);
            }
        }

        return result;
    }

    void report() const {
        std::cout
            << "Deployment: " << name_
            << "\nDesired: " << pods_.size()
            << "\nReady: " << readyReplicas()
            << "\nEndpoints: ";

        for (const auto& endpoint : endpoints()) {
            std::cout << endpoint << " ";
        }

        std::cout << "\n\n";
    }
};

class HorizontalPodAutoscaler {
private:
    int minimum_;
    int maximum_;
    int targetCPU_;

public:
    HorizontalPodAutoscaler(int minimum, int maximum, int targetCPU)
        : minimum_(minimum),
          maximum_(maximum),
          targetCPU_(targetCPU) {

        if (minimum_ < 1 || maximum_ < minimum_ ||
            targetCPU_ < 1 || targetCPU_ > 100) {
            throw KubernetesException("Invalid HPA configuration.");
        }
    }

    int calculate(int current, double observedCPU) const {
        if (current < 1 || !std::isfinite(observedCPU) ||
            observedCPU < 0) {
            throw KubernetesException("Invalid scaling metrics.");
        }

        int desired = static_cast<int>(
            std::ceil(current * observedCPU / targetCPU_)
        );

        return std::clamp(desired, minimum_, maximum_);
    }

    void apply(Deployment& deployment, double observedCPU) const {
        int desired = calculate(
            deployment.desiredReplicas(),
            observedCPU
        );

        deployment.scale(desired);
    }
};

class KubernetesCluster {
private:
    std::map<std::string, std::unique_ptr<Deployment>> deployments_;
    std::map<std::string, Service> services_;
    std::map<std::string, PersistentVolumeClaim> claims_;
    std::map<std::string, SecretMetadata> secrets_;
    std::vector<IngressRule> ingress_;

public:
    void addDeployment(
        std::unique_ptr<Deployment> deployment
    ) {
        if (!deployment) {
            throw KubernetesException("Null deployment.");
        }

        const std::string name = deployment->name();

        if (deployments_.count(name)) {
            throw KubernetesException("Duplicate deployment.");
        }

        deployments_.emplace(name, std::move(deployment));
    }

    void addService(const Service& service) {
        service.validate();

        if (!deployments_.count(service.deployment)) {
            throw KubernetesException("Service deployment not found.");
        }

        if (services_.count(service.name)) {
            throw KubernetesException("Duplicate service.");
        }

        services_.emplace(service.name, service);
    }

    void addClaim(const PersistentVolumeClaim& claim) {
        claim.validate();

        if (claims_.count(claim.name)) {
            throw KubernetesException("Duplicate storage claim.");
        }

        claims_.emplace(claim.name, claim);
    }

    void addSecret(const SecretMetadata& secret) {
        secret.validate();

        if (secrets_.count(secret.name)) {
            throw KubernetesException("Duplicate secret.");
        }

        secrets_.emplace(secret.name, secret);
    }

    void addIngress(const IngressRule& rule) {
        rule.validate();

        auto service = services_.find(rule.service);

        if (service == services_.end()) {
            throw KubernetesException("Ingress service not found.");
        }

        if (service->second.port != rule.servicePort) {
            throw KubernetesException("Ingress port mismatch.");
        }

        auto duplicate = std::find_if(
            ingress_.begin(),
            ingress_.end(),
            [&](const IngressRule& existing) {
                return existing.hostname == rule.hostname &&
                       existing.path == rule.path;
            }
        );

        if (duplicate != ingress_.end()) {
            throw KubernetesException("Duplicate ingress route.");
        }

        ingress_.push_back(rule);
    }

    Deployment& deployment(const std::string& name) {
        auto found = deployments_.find(name);

        if (found == deployments_.end()) {
            throw KubernetesException("Deployment not found.");
        }

        return *found->second;
    }

    std::string resolveRoute(
        const std::string& hostname,
        const std::string& path
    ) const {
        const IngressRule* selected = nullptr;

        for (const auto& rule : ingress_) {
            if (rule.hostname != hostname) {
                continue;
            }

            bool matches =
                rule.path == "/" ||
                path == rule.path ||
                (
                    path.size() > rule.path.size() &&
                    path.compare(0, rule.path.size(), rule.path) == 0 &&
                    path[rule.path.size()] == '/'
                );

            if (matches &&
                (!selected || rule.path.size() > selected->path.size())) {
                selected = &rule;
            }
        }

        if (!selected) {
            throw KubernetesException("No ingress route matches request.");
        }

        return selected->service;
    }

    void report() const {
        for (const auto& [name, deployment] : deployments_) {
            deployment->report();
        }

        std::cout << "Services: " << services_.size() << '\n';
        std::cout << "Persistent claims: " << claims_.size() << '\n';
        std::cout << "Secrets: " << secrets_.size() << '\n';
        std::cout << "Ingress routes: " << ingress_.size() << '\n';
    }
};

int main() {
    try {
        KubernetesCluster cluster;

        ResourceRequirements applicationResources{
            250, 256, 500, 512
        };

        ResourceRequirements databaseResources{
            500, 1024, 1000, 2048
        };

        ContainerSpec frontend{
            "frontend",
            "nginx:1.27",
            80,
            applicationResources
        };

        ContainerSpec api{
            "api",
            "node:22-alpine",
            3000,
            applicationResources
        };

        ContainerSpec database{
            "database",
            "postgres:17",
            5432,
            databaseResources
        };

        ContainerSpec cache{
            "cache",
            "redis:7.4",
            6379,
            applicationResources
        };

        cluster.addDeployment(
            std::make_unique<Deployment>("frontend", frontend, 2)
        );

        cluster.addDeployment(
            std::make_unique<Deployment>("api", api, 3)
        );

        cluster.addDeployment(
            std::make_unique<Deployment>("database", database, 1)
        );

        cluster.addDeployment(
            std::make_unique<Deployment>("cache", cache, 1)
        );

        cluster.addService({
            "frontend-service", "frontend", 80, 80
        });

        cluster.addService({
            "api-service", "api", 80, 3000
        });

        cluster.addService({
            "database-service", "database", 5432, 5432
        });

        cluster.addService({
            "cache-service", "cache", 6379, 6379
        });

        cluster.addClaim({
            "postgres-data",
            20,
            AccessMode::ReadWriteOnce,
            "standard"
        });

        cluster.addSecret({
            "database-credentials",
            {"username", "password"}
        });

        cluster.addIngress({
            "app.example.com",
            "/",
            "frontend-service",
            80
        });

        cluster.addIngress({
            "app.example.com",
            "/api",
            "api-service",
            80
        });

        std::cout << "INITIAL CLUSTER STATE\n";
        cluster.report();

        HorizontalPodAutoscaler apiHPA(2, 10, 70);

        Deployment& apiDeployment = cluster.deployment("api");

        std::cout << "\nAUTOSCALING\n";

        std::cout
            << "Desired replicas: "
            << apiHPA.calculate(
                apiDeployment.desiredReplicas(),
                140
            )
            << '\n';

        apiHPA.apply(apiDeployment, 140);
        apiDeployment.report();

        std::cout << "\nPOD FAILURE RECOVERY\n";

        apiDeployment.failPod(0);

        std::cout
            << "Ready before reconciliation: "
            << apiDeployment.readyReplicas()
            << '\n';

        apiDeployment.reconcile();

        std::cout
            << "Ready after reconciliation: "
            << apiDeployment.readyReplicas()
            << '\n';

        std::cout << "\nINGRESS ROUTING\n";

        std::cout
            << "/api/users -> "
            << cluster.resolveRoute(
                "app.example.com",
                "/api/users"
            )
            << '\n';

        std::cout << "\nFINAL CLUSTER STATE\n";
        cluster.report();

    } catch (const std::exception& error) {
        std::cerr
            << "Kubernetes operation failed: "
            << error.what()
            << '\n';

        return 1;
    }

    return 0;
}
