#include <algorithm>
#include <cstdint>
#include <iostream>
#include <map>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

/*
 * Kubernetes Service networking and routing engine.
 * C++17 | Standard library only.
 *
 * Models:
 * ClusterIP, NodePort, LoadBalancer, DNS,
 * Pod readiness, endpoint selection and routing.
 */

enum class ServiceType {
    ClusterIP,
    NodePort,
    LoadBalancer
};

enum class ServiceState {
    Pending,
    Active,
    Failed
};

enum class Protocol {
    TCP,
    UDP
};

std::string toString(ServiceType type) {
    switch (type) {
        case ServiceType::ClusterIP: return "ClusterIP";
        case ServiceType::NodePort: return "NodePort";
        case ServiceType::LoadBalancer: return "LoadBalancer";
    }
    throw std::runtime_error("Unknown Service type");
}

std::string toString(ServiceState state) {
    switch (state) {
        case ServiceState::Pending: return "Pending";
        case ServiceState::Active: return "Active";
        case ServiceState::Failed: return "Failed";
    }
    throw std::runtime_error("Unknown Service state");
}

class KubernetesException : public std::runtime_error {
public:
    explicit KubernetesException(const std::string& message)
        : std::runtime_error(message) {}
};

class ValidationException : public KubernetesException {
public:
    using KubernetesException::KubernetesException;
};

class NotFoundException : public KubernetesException {
public:
    using KubernetesException::KubernetesException;
};

class EndpointException : public KubernetesException {
public:
    using KubernetesException::KubernetesException;
};

void validateName(const std::string& name) {
    if (name.empty() || name.size() > 253) {
        throw ValidationException("Invalid Kubernetes resource name");
    }

    if (
        name.front() == '-' ||
        name.back() == '-'
    ) {
        throw ValidationException("Invalid resource name boundary");
    }

    for (char c : name) {
        if (
            !((c >= 'a' && c <= 'z') ||
              (c >= '0' && c <= '9') ||
              c == '-')
        ) {
            throw ValidationException("Invalid resource name character");
        }
    }
}

void validatePort(int port) {
    if (port < 1 || port > 65535) {
        throw ValidationException("Port must be between 1 and 65535");
    }
}

struct Pod {
    std::string name;
    std::string nameSpace;
    std::string ip;
    std::map<std::string, std::string> labels;
    std::map<std::string, int> ports;
    bool ready = true;
};

struct ServicePort {
    std::string name;
    int port;
    int targetPort;
    Protocol protocol = Protocol::TCP;
    std::optional<int> nodePort;
};

struct Service {
    std::string name;
    std::string nameSpace;
    std::map<std::string, std::string> selector;
    ServiceType type;
    std::vector<ServicePort> ports;
    std::string clusterIP;
    std::string externalIP;
    ServiceState state = ServiceState::Pending;
    std::set<std::string> endpoints;

    std::string key() const {
        return nameSpace + "/" + name;
    }

    std::string dnsName() const {
        return name + "." + nameSpace + ".svc.cluster.local";
    }
};

class IPPool {
private:
    std::string prefix;
    int first;
    int last;
    std::set<std::string> allocated;

public:
    IPPool(std::string prefix, int first, int last)
        : prefix(std::move(prefix)),
          first(first),
          last(last) {}

    std::string allocate() {
        for (int i = first; i <= last; ++i) {
            std::string address = prefix + std::to_string(i);

            if (allocated.insert(address).second) {
                return address;
            }
        }

        throw KubernetesException("IP address pool exhausted");
    }

    void release(const std::string& address) {
        allocated.erase(address);
    }
};

class DNSRegistry {
private:
    std::unordered_map<std::string, std::string> records;

public:
    void registerService(const Service& service) {
        records[service.dnsName()] = service.clusterIP;
        records[
            service.name + "." + service.nameSpace
        ] = service.clusterIP;
    }

    void unregisterService(const Service& service) {
        records.erase(service.dnsName());
        records.erase(
            service.name + "." + service.nameSpace
        );
    }

    std::string resolve(const std::string& hostname) const {
        auto it = records.find(hostname);

        if (it == records.end()) {
            throw NotFoundException(
                "DNS record not found: " + hostname
            );
        }

        return it->second;
    }
};

class KubernetesCluster {
private:
    std::unordered_map<std::string, Pod> pods;
    std::unordered_map<std::string, Service> services;

    std::map<int, std::string> nodePorts;

    std::unordered_map<std::string, std::size_t> counters;

    std::set<std::string> nodes = {
        "192.168.1.10",
        "192.168.1.11"
    };

    IPPool clusterPool{"10.96.0.", 1, 254};
    IPPool externalPool{"203.0.113.", 1, 14};

    DNSRegistry dns;

    static std::string key(
        const std::string& name,
        const std::string& nameSpace
    ) {
        return nameSpace + "/" + name;
    }

    bool matches(const Pod& pod, const Service& service) const {
        if (pod.nameSpace != service.nameSpace || !pod.ready) {
            return false;
        }

        for (const auto& [label, value] : service.selector) {
            auto it = pod.labels.find(label);

            if (it == pod.labels.end() || it->second != value) {
                return false;
            }
        }

        return true;
    }

    Pod selectEndpoint(Service& service) {
        if (service.endpoints.empty()) {
            throw EndpointException(
                "No healthy endpoints: " + service.key()
            );
        }

        // Ordered endpoint set makes selection deterministic.
        std::vector<std::string> endpoints(
            service.endpoints.begin(),
            service.endpoints.end()
        );

        std::size_t& counter = counters[service.key()];
        const std::string& ip =
            endpoints[counter % endpoints.size()];

        ++counter;

        for (const auto& [podKey, pod] : pods) {
            if (pod.ip == ip && pod.ready) {
                return pod;
            }
        }

        throw EndpointException("Selected endpoint disappeared");
    }

    Service& getService(
        const std::string& name,
        const std::string& nameSpace
    ) {
        auto it = services.find(key(name, nameSpace));

        if (it == services.end()) {
            throw NotFoundException("Service not found");
        }

        return it->second;
    }

    const ServicePort& getPort(
        const Service& service,
        int portNumber
    ) const {
        auto it = std::find_if(
            service.ports.begin(),
            service.ports.end(),
            [portNumber](const ServicePort& port) {
                return port.port == portNumber;
            }
        );

        if (it == service.ports.end()) {
            throw ValidationException("Service port not exposed");
        }

        return *it;
    }

    void validateService(const Service& service) const {
        validateName(service.name);
        validateName(service.nameSpace);

        if (service.selector.empty()) {
            throw ValidationException("Selector cannot be empty");
        }

        if (service.ports.empty()) {
            throw ValidationException("Service requires at least one port");
        }

        std::set<std::string> names;

        for (const auto& port : service.ports) {
            validateName(port.name);
            validatePort(port.port);
            validatePort(port.targetPort);

            if (!names.insert(port.name).second) {
                throw ValidationException("Duplicate Service port name");
            }

            if (service.type == ServiceType::ClusterIP) {
                if (port.nodePort.has_value()) {
                    throw ValidationException(
                        "ClusterIP cannot declare NodePort"
                    );
                }
            } else {
                if (!port.nodePort.has_value()) {
                    throw ValidationException(
                        "NodePort is required for external Service types"
                    );
                }

                if (
                    *port.nodePort < 30000 ||
                    *port.nodePort > 32767
                ) {
                    throw ValidationException(
                        "NodePort outside valid range"
                    );
                }
            }
        }
    }

public:
    DNSRegistry& dnsRegistry() {
        return dns;
    }

    void addPod(const Pod& pod) {
        validateName(pod.name);
        validateName(pod.nameSpace);

        const std::string podKey = key(pod.name, pod.nameSpace);

        if (pods.count(podKey)) {
            throw ValidationException("Duplicate Pod");
        }

        for (const auto& [existingKey, existing] : pods) {
            if (existing.ip == pod.ip) {
                throw ValidationException("Duplicate Pod IP");
            }
        }

        for (const auto& [name, port] : pod.ports) {
            validateName(name);
            validatePort(port);
        }

        pods.emplace(podKey, pod);
        reconcileNamespace(pod.nameSpace);
    }

    void setReadiness(
        const std::string& name,
        const std::string& nameSpace,
        bool ready
    ) {
        auto it = pods.find(key(name, nameSpace));

        if (it == pods.end()) {
            throw NotFoundException("Pod not found");
        }

        it->second.ready = ready;
        reconcileNamespace(nameSpace);
    }

    void reconcileNamespace(const std::string& nameSpace) {
        for (auto& [serviceKey, service] : services) {
            if (service.nameSpace == nameSpace) {
                reconcile(service);
            }
        }
    }

    void reconcile(Service& service) {
        std::set<std::string> newEndpoints;

        for (const auto& [podKey, pod] : pods) {
            if (matches(pod, service)) {
                newEndpoints.insert(pod.ip);
            }
        }

        service.endpoints = std::move(newEndpoints);

        service.state = service.endpoints.empty()
            ? ServiceState::Pending
            : ServiceState::Active;
    }

    void createService(Service service) {
        validateService(service);

        if (services.count(service.key())) {
            throw ValidationException("Service already exists");
        }

        std::vector<int> reserved;

        try {
            for (const auto& port : service.ports) {
                if (!port.nodePort.has_value()) {
                    continue;
                }

                int number = *port.nodePort;

                if (nodePorts.count(number)) {
                    throw ValidationException("NodePort conflict");
                }

                nodePorts[number] = service.key();
                reserved.push_back(number);
            }

            service.clusterIP = clusterPool.allocate();

            if (service.type == ServiceType::LoadBalancer) {
                service.externalIP = externalPool.allocate();
            }

            reconcile(service);

            const std::string serviceKey = service.key();

            services.emplace(serviceKey, std::move(service));

            dns.registerService(services.at(serviceKey));

        } catch (...) {
            for (int port : reserved) {
                nodePorts.erase(port);
            }

            if (!service.clusterIP.empty()) {
                clusterPool.release(service.clusterIP);
            }

            if (!service.externalIP.empty()) {
                externalPool.release(service.externalIP);
            }

            throw;
        }
    }

    std::map<std::string, std::string> connect(
        const std::string& name,
        const std::string& nameSpace,
        int servicePort
    ) {
        Service& service = getService(name, nameSpace);
        const ServicePort& port = getPort(service, servicePort);

        Pod pod = selectEndpoint(service);

        auto target = std::find_if(
            pod.ports.begin(),
            pod.ports.end(),
            [&](const auto& entry) {
                return entry.second == port.targetPort;
            }
        );

        if (target == pod.ports.end()) {
            throw EndpointException("Target port not exposed by Pod");
        }

        return {
            {"service", service.dnsName()},
            {"clusterIP", service.clusterIP},
            {"servicePort", std::to_string(port.port)},
            {"pod", pod.name},
            {"podIP", pod.ip},
            {"targetPort", std::to_string(port.targetPort)},
            {"status", "CONNECTED"}
        };
    }

    std::map<std::string, std::string> connectNodePort(
        const std::string& nodeIP,
        int nodePort
    ) {
        if (!nodes.count(nodeIP)) {
            throw ValidationException("Unknown node IP");
        }

        auto it = nodePorts.find(nodePort);

        if (it == nodePorts.end()) {
            throw NotFoundException("NodePort not registered");
        }

        auto serviceIt = services.find(it->second);

        if (serviceIt == services.end()) {
            throw NotFoundException("NodePort Service missing");
        }

        Service& service = serviceIt->second;

        auto portIt = std::find_if(
            service.ports.begin(),
            service.ports.end(),
            [nodePort](const ServicePort& port) {
                return port.nodePort == nodePort;
            }
        );

        if (portIt == service.ports.end()) {
            throw NotFoundException("NodePort mapping missing");
        }

        Pod pod = selectEndpoint(service);

        return {
            {"nodeIP", nodeIP},
            {"nodePort", std::to_string(nodePort)},
            {"service", service.key()},
            {"podIP", pod.ip},
            {"targetPort", std::to_string(portIt->targetPort)},
            {"status", "CONNECTED"}
        };
    }

    std::map<std::string, std::string> connectLoadBalancer(
        const std::string& externalIP,
        int servicePort
    ) {
        for (auto& [serviceKey, service] : services) {
            if (
                service.type == ServiceType::LoadBalancer &&
                service.externalIP == externalIP
            ) {
                return connect(
                    service.name,
                    service.nameSpace,
                    servicePort
                );
            }
        }

        throw NotFoundException("LoadBalancer address not found");
    }

    void deleteService(
        const std::string& name,
        const std::string& nameSpace
    ) {
        const std::string serviceKey = key(name, nameSpace);

        auto it = services.find(serviceKey);

        if (it == services.end()) {
            throw NotFoundException("Service not found");
        }

        Service& service = it->second;

        dns.unregisterService(service);

        for (const auto& port : service.ports) {
            if (port.nodePort.has_value()) {
                nodePorts.erase(*port.nodePort);
            }
        }

        clusterPool.release(service.clusterIP);

        if (!service.externalIP.empty()) {
            externalPool.release(service.externalIP);
        }

        counters.erase(serviceKey);
        services.erase(it);
    }

    void printReport() const {
        std::cout << "\nKUBERNETES SERVICE INVENTORY\n";

        for (const auto& [key, service] : services) {
            std::cout
                << "\nService: " << key
                << "\nType: " << toString(service.type)
                << "\nClusterIP: " << service.clusterIP
                << "\nExternalIP: "
                << (
                    service.externalIP.empty()
                    ? "None"
                    : service.externalIP
                )
                << "\nDNS: " << service.dnsName()
                << "\nState: " << toString(service.state)
                << "\nEndpoints: ";

            for (const auto& endpoint : service.endpoints) {
                std::cout << endpoint << " ";
            }

            std::cout << "\n";
        }
    }
};

void printResult(
    const std::map<std::string, std::string>& result
) {
    for (const auto& [key, value] : result) {
        std::cout << key << ": " << value << "\n";
    }
}

int main() {
    try {
        KubernetesCluster cluster;

        cluster.addPod({
            "api-1",
            "production",
            "10.244.1.10",
            {{"app", "api"}, {"tier", "backend"}},
            {{"http", 8080}},
            true
        });

        cluster.addPod({
            "api-2",
            "production",
            "10.244.2.10",
            {{"app", "api"}, {"tier", "backend"}},
            {{"http", 8080}},
            true
        });

        cluster.addPod({
            "frontend-1",
            "production",
            "10.244.1.20",
            {{"app", "frontend"}},
            {{"http", 3000}},
            true
        });

        Service internal;
        internal.name = "api";
        internal.nameSpace = "production";
        internal.selector = {{"app", "api"}};
        internal.type = ServiceType::ClusterIP;
        internal.ports = {
            {"http", 80, 8080, Protocol::TCP, std::nullopt}
        };

        cluster.createService(internal);

        Service nodeService;
        nodeService.name = "frontend";
        nodeService.nameSpace = "production";
        nodeService.selector = {{"app", "frontend"}};
        nodeService.type = ServiceType::NodePort;
        nodeService.ports = {
            {"http", 80, 3000, Protocol::TCP, 30080}
        };

        cluster.createService(nodeService);

        Service publicService;
        publicService.name = "public-api";
        publicService.nameSpace = "production";
        publicService.selector = {{"app", "api"}};
        publicService.type = ServiceType::LoadBalancer;
        publicService.ports = {
            {"https", 443, 8080, Protocol::TCP, 30443}
        };

        cluster.createService(publicService);

        std::cout << "\nCLUSTERIP CONNECTION\n";

        printResult(
            cluster.connect("api", "production", 80)
        );

        std::cout << "\nNODEPORT CONNECTION\n";

        printResult(
            cluster.connectNodePort("192.168.1.10", 30080)
        );

        std::cout << "\nDNS LOOKUP\n";

        std::cout
            << cluster.dnsRegistry().resolve(
                "api.production.svc.cluster.local"
            )
            << "\n";

        std::cout << "\nLOADBALANCER CONNECTION\n";

        printResult(
            cluster.connectLoadBalancer(
                "203.0.113.1", 443
            )
        );

        std::cout << "\nREADINESS UPDATE\n";

        cluster.setReadiness(
            "api-1", "production", false
        );

        cluster.printReport();

        std::cout << "\nFAILURE HANDLING\n";

        try {
            cluster.connect("missing", "production", 80);
        } catch (const KubernetesException& error) {
            std::cout << "Expected error: "
                      << error.what() << "\n";
        }

        cluster.setReadiness(
            "api-2", "production", false
        );

        try {
            cluster.connect("api", "production", 80);
        } catch (const EndpointException& error) {
            std::cout << "Expected endpoint error: "
                      << error.what() << "\n";
        }

        std::cout << "\nALL OPERATIONS COMPLETED\n";

    } catch (const std::exception& error) {
        std::cerr << "FATAL ERROR: " << error.what() << "\n";
        return 1;
    }

    return 0;
}
