#include <algorithm>
#include <cstdint>
#include <iostream>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>
#include <sstream>

using namespace std;

// ============================================================
// KUBERNETES NETWORKING ENGINE
// C++17
//
// Models:
// CNI allocation, Pod networking, Services, NetworkPolicies,
// ingress routing, connectivity evaluation and diagnostics.
// ============================================================

enum class Protocol {
    TCP,
    UDP
};

enum class Direction {
    Ingress,
    Egress
};

enum class PodStatus {
    Pending,
    Running,
    Failed
};

enum class Decision {
    Allowed,
    Denied
};

// ============================================================
// UTILITIES
// ============================================================

void validatePort(int port) {
    if (port < 1 || port > 65535) {
        throw invalid_argument("Invalid network port.");
    }
}

string protocolName(Protocol protocol) {
    return protocol == Protocol::TCP ? "TCP" : "UDP";
}

// ============================================================
// IPV4 AND CIDR
// ============================================================

uint32_t ipv4ToInteger(const string& address) {
    stringstream stream(address);
    string part;
    uint32_t result = 0;

    for (int i = 0; i < 4; ++i) {
        if (!getline(stream, part, '.')) {
            throw invalid_argument("Invalid IPv4 address.");
        }

        int value = stoi(part);

        if (value < 0 || value > 255) {
            throw invalid_argument("Invalid IPv4 octet.");
        }

        result = (result << 8) | static_cast<uint32_t>(value);
    }

    if (getline(stream, part, '.')) {
        throw invalid_argument("Too many IPv4 octets.");
    }

    return result;
}

string integerToIPv4(uint32_t address) {
    return to_string((address >> 24) & 255) + "." +
           to_string((address >> 16) & 255) + "." +
           to_string((address >> 8) & 255) + "." +
           to_string(address & 255);
}

class CNIAddressPool {
private:
    uint32_t network;
    uint32_t broadcast;
    uint32_t nextAddress;

    set<uint32_t> allocated;

public:
    explicit CNIAddressPool(const string& cidr) {
        size_t position = cidr.find('/');

        if (position == string::npos) {
            throw invalid_argument("CIDR prefix required.");
        }

        uint32_t address = ipv4ToInteger(
            cidr.substr(0, position)
        );

        int prefix = stoi(cidr.substr(position + 1));

        if (prefix < 0 || prefix > 30) {
            throw invalid_argument("Unsupported Pod CIDR prefix.");
        }

        uint32_t mask =
            0xFFFFFFFFu << (32 - prefix);

        network = address & mask;
        broadcast = network | ~mask;

        nextAddress = network + 1;
    }

    string allocate() {
        if (allocated.size() >= broadcast - network - 1) {
            throw runtime_error("CNI address pool exhausted.");
        }

        while (nextAddress < broadcast) {
            uint32_t candidate = nextAddress++;

            if (allocated.insert(candidate).second) {
                return integerToIPv4(candidate);
            }
        }

        throw runtime_error("No available Pod IP.");
    }

    void release(const string& address) {
        uint32_t value = ipv4ToInteger(address);

        if (allocated.erase(value) == 0) {
            throw runtime_error("IP address is not allocated.");
        }
    }

    bool contains(const string& address) const {
        uint32_t value = ipv4ToInteger(address);

        return value > network && value < broadcast;
    }

    size_t size() const {
        return allocated.size();
    }
};

// ============================================================
// POD
// ============================================================

struct Pod {
    string name;
    string nameSpace;
    string node;
    string ip;

    map<string, string> labels;
    map<int, Protocol> ports;

    PodStatus status = PodStatus::Pending;

    string id() const {
        return nameSpace + "/" + name;
    }
};

// ============================================================
// LABEL SELECTOR
// ============================================================

bool matchesLabels(
    const map<string, string>& labels,
    const map<string, string>& selector
) {
    for (const auto& entry : selector) {
        auto it = labels.find(entry.first);

        if (it == labels.end() || it->second != entry.second) {
            return false;
        }
    }

    return true;
}

// ============================================================
// NETWORK POLICY
// ============================================================

struct NetworkRule {
    Direction direction;

    map<string, string> peerLabels;
    string peerNamespace;

    set<int> ports;
    Protocol protocol = Protocol::TCP;
};

struct NetworkPolicy {
    string name;
    string nameSpace;

    map<string, string> podSelector;

    set<Direction> policyTypes;
    vector<NetworkRule> rules;

    bool selects(const Pod& pod) const {
        return (
            pod.nameSpace == nameSpace &&
            matchesLabels(pod.labels, podSelector)
        );
    }

    bool matches(
        const NetworkRule& rule,
        const Pod& source,
        const Pod& destination,
        int port,
        Protocol protocol
    ) const {

        if (rule.protocol != protocol) {
            return false;
        }

        if (!rule.ports.empty() &&
            rule.ports.count(port) == 0) {
            return false;
        }

        const Pod& peer =
            rule.direction == Direction::Ingress
                ? source
                : destination;

        if (!rule.peerNamespace.empty() &&
            peer.nameSpace != rule.peerNamespace) {
            return false;
        }

        return matchesLabels(peer.labels, rule.peerLabels);
    }
};

// ============================================================
// SERVICE
// ============================================================

struct Service {
    string name;
    string nameSpace;

    map<string, string> selector;

    int port;
    int targetPort;

    Protocol protocol = Protocol::TCP;

    string clusterIP;
    vector<string> endpoints;
};

// ============================================================
// INGRESS
// ============================================================

struct IngressRoute {
    string host;
    string path;

    string serviceName;
    string nameSpace;

    int servicePort;
};

// ============================================================
// CLUSTER NETWORK ENGINE
// ============================================================

class KubernetesNetwork {
private:
    CNIAddressPool cni;

    map<string, Pod> pods;
    map<string, Service> services;

    vector<NetworkPolicy> policies;
    vector<IngressRoute> ingressRoutes;

    size_t eventCount = 0;

    static string serviceKey(
        const string& nameSpace,
        const string& name
    ) {
        return nameSpace + "/" + name;
    }

    void record(const string& message) {
        ++eventCount;
        cout << "[NETWORK EVENT " << eventCount
             << "] " << message << '\n';
    }

public:
    explicit KubernetesNetwork(const string& podCIDR)
        : cni(podCIDR) {}

    // --------------------------------------------------------
    // POD MANAGEMENT
    // --------------------------------------------------------

    void createPod(Pod pod) {
        string key = pod.id();

        if (pods.count(key)) {
            throw runtime_error("Duplicate Pod.");
        }

        pod.ip = cni.allocate();
        pod.status = PodStatus::Running;

        pods.emplace(key, pod);

        record("POD_CREATED " + key + " " + pod.ip);

        reconcileServices();
    }

    void deletePod(const string& nameSpace, const string& name) {
        string key = serviceKey(nameSpace, name);

        auto it = pods.find(key);

        if (it == pods.end()) {
            throw runtime_error("Pod not found.");
        }

        cni.release(it->second.ip);

        pods.erase(it);

        reconcileServices();

        record("POD_DELETED " + key);
    }

    Pod& getPod(const string& nameSpace, const string& name) {
        string key = serviceKey(nameSpace, name);

        auto it = pods.find(key);

        if (it == pods.end()) {
            throw runtime_error("Pod not found: " + key);
        }

        return it->second;
    }

    // --------------------------------------------------------
    // POLICY MANAGEMENT
    // --------------------------------------------------------

    void addPolicy(NetworkPolicy policy) {
        for (const auto& existing : policies) {
            if (
                existing.name == policy.name &&
                existing.nameSpace == policy.nameSpace
            ) {
                throw runtime_error("Duplicate NetworkPolicy.");
            }
        }

        if (policy.policyTypes.empty()) {
            throw invalid_argument("Policy type required.");
        }

        policies.push_back(move(policy));

        record("NETWORK_POLICY_CREATED");
    }

    bool evaluateDirection(
        const Pod& source,
        const Pod& destination,
        int port,
        Protocol protocol,
        Direction direction
    ) const {

        const Pod& target =
            direction == Direction::Ingress
                ? destination
                : source;

        bool isolated = false;
        bool allowed = false;

        for (const auto& policy : policies) {
            if (
                !policy.policyTypes.count(direction) ||
                !policy.selects(target)
            ) {
                continue;
            }

            isolated = true;

            for (const auto& rule : policy.rules) {
                if (rule.direction != direction) {
                    continue;
                }

                if (policy.matches(
                    rule,
                    source,
                    destination,
                    port,
                    protocol
                )) {
                    allowed = true;
                }
            }
        }

        // No selecting policy means no isolation for this direction.
        // Multiple policies combine their allowed traffic additively.
        return !isolated || allowed;
    }

    // --------------------------------------------------------
    // CONNECTION EVALUATION
    // --------------------------------------------------------

    Decision evaluateConnection(
        const Pod& source,
        const Pod& destination,
        int port,
        Protocol protocol = Protocol::TCP
    ) const {

        validatePort(port);

        if (
            source.status != PodStatus::Running ||
            destination.status != PodStatus::Running
        ) {
            return Decision::Denied;
        }

        if (
            !cni.contains(source.ip) ||
            !cni.contains(destination.ip)
        ) {
            return Decision::Denied;
        }

        auto targetPort = destination.ports.find(port);

        if (
            targetPort == destination.ports.end() ||
            targetPort->second != protocol
        ) {
            return Decision::Denied;
        }

        if (source.id() == destination.id()) {
            return Decision::Allowed;
        }

        bool egressAllowed = evaluateDirection(
            source,
            destination,
            port,
            protocol,
            Direction::Egress
        );

        bool ingressAllowed = evaluateDirection(
            source,
            destination,
            port,
            protocol,
            Direction::Ingress
        );

        return egressAllowed && ingressAllowed
            ? Decision::Allowed
            : Decision::Denied;
    }

    // --------------------------------------------------------
    // SERVICE MANAGEMENT
    // --------------------------------------------------------

    void createService(Service service) {
        validatePort(service.port);
        validatePort(service.targetPort);

        string key = serviceKey(
            service.nameSpace,
            service.name
        );

        if (services.count(key)) {
            throw runtime_error("Duplicate Service.");
        }

        services.emplace(key, move(service));

        reconcileServices();

        record("SERVICE_CREATED " + key);
    }

    void reconcileService(Service& service) {
        service.endpoints.clear();

        for (const auto& entry : pods) {
            const Pod& pod = entry.second;

            if (
                pod.nameSpace != service.nameSpace ||
                pod.status != PodStatus::Running ||
                !matchesLabels(pod.labels, service.selector)
            ) {
                continue;
            }

            auto port = pod.ports.find(service.targetPort);

            if (
                port != pod.ports.end() &&
                port->second == service.protocol
            ) {
                service.endpoints.push_back(pod.id());
            }
        }
    }

    void reconcileServices() {
        for (auto& entry : services) {
            reconcileService(entry.second);
        }
    }

    const Service& getService(
        const string& nameSpace,
        const string& name
    ) const {
        auto it = services.find(serviceKey(nameSpace, name));

        if (it == services.end()) {
            throw runtime_error("Service not found.");
        }

        return it->second;
    }

    // --------------------------------------------------------
    // SERVICE COMMUNICATION
    // --------------------------------------------------------

    const Pod* accessService(
        const string& nameSpace,
        const string& serviceName,
        const Pod& source
    ) {

        auto serviceIt = services.find(
            serviceKey(nameSpace, serviceName)
        );

        if (serviceIt == services.end()) {
            throw runtime_error("Service does not exist.");
        }

        Service& service = serviceIt->second;

        reconcileService(service);

        for (const string& endpointID : service.endpoints) {
            size_t separator = endpointID.find('/');

            string ns = endpointID.substr(0, separator);
            string name = endpointID.substr(separator + 1);

            const Pod& endpoint = getPod(ns, name);

            if (
                evaluateConnection(
                    source,
                    endpoint,
                    service.targetPort,
                    service.protocol
                ) == Decision::Allowed
            ) {
                record("SERVICE_CONNECTED " + service.name);

                return &endpoint;
            }
        }

        record("SERVICE_UNAVAILABLE " + service.name);

        return nullptr;
    }

    // --------------------------------------------------------
    // INGRESS ROUTING
    // --------------------------------------------------------

    void addIngressRoute(IngressRoute route) {
        validatePort(route.servicePort);

        if (route.host.empty() || route.path.empty() ||
            route.path.front() != '/') {
            throw invalid_argument("Invalid ingress route.");
        }

        ingressRoutes.push_back(move(route));
    }

    const Pod* routeIngress(
        const string& host,
        const string& path,
        const Pod& source
    ) {

        vector<const IngressRoute*> matches;

        for (const auto& route : ingressRoutes) {
            if (
                route.host == host &&
                path.compare(0, route.path.size(), route.path) == 0
            ) {
                matches.push_back(&route);
            }
        }

        if (matches.empty()) {
            return nullptr;
        }

        const auto* selected = *max_element(
            matches.begin(),
            matches.end(),
            [](const auto* a, const auto* b) {
                return a->path.size() < b->path.size();
            }
        );

        const Service& service = getService(
            selected->nameSpace,
            selected->serviceName
        );

        if (service.port != selected->servicePort) {
            return nullptr;
        }

        return accessService(
            selected->nameSpace,
            selected->serviceName,
            source
        );
    }

    // --------------------------------------------------------
    // DIAGNOSTICS
    // --------------------------------------------------------

    void diagnostics() {
        reconcileServices();

        cout << "\n=== NETWORK DIAGNOSTICS ===\n";

        cout << "Pods: " << pods.size() << '\n';
        cout << "Services: " << services.size() << '\n';
        cout << "Policies: " << policies.size() << '\n';
        cout << "Allocated IPs: " << cni.size() << '\n';

        for (const auto& entry : services) {
            const Service& service = entry.second;

            cout << "Service " << service.name
                 << ": " << service.endpoints.size()
                 << " endpoints\n";
        }

        cout << "Recorded events: " << eventCount << '\n';
    }
};

// ============================================================
// MAIN SCENARIO
// ============================================================

int main() {
    try {
        KubernetesNetwork cluster("10.244.0.0/24");

        Pod frontend{
            "frontend",
            "production",
            "worker-01",
            "",
            {{"app", "frontend"}},
            {{3000, Protocol::TCP}}
        };

        Pod backend{
            "backend",
            "production",
            "worker-02",
            "",
            {{"app", "backend"}},
            {{8080, Protocol::TCP}}
        };

        Pod database{
            "database",
            "production",
            "worker-03",
            "",
            {{"app", "database"}},
            {{5432, Protocol::TCP}}
        };

        cluster.createPod(frontend);
        cluster.createPod(backend);
        cluster.createPod(database);

        // Backend accepts ingress only from frontend.
        NetworkPolicy backendPolicy;

        backendPolicy.name = "backend-ingress";
        backendPolicy.nameSpace = "production";
        backendPolicy.podSelector = {{"app", "backend"}};
        backendPolicy.policyTypes = {Direction::Ingress};

        backendPolicy.rules.push_back({
            Direction::Ingress,
            {{"app", "frontend"}},
            "production",
            {8080},
            Protocol::TCP
        });

        cluster.addPolicy(backendPolicy);

        // Database accepts ingress only from backend.
        NetworkPolicy databasePolicy;

        databasePolicy.name = "database-ingress";
        databasePolicy.nameSpace = "production";
        databasePolicy.podSelector = {{"app", "database"}};
        databasePolicy.policyTypes = {Direction::Ingress};

        databasePolicy.rules.push_back({
            Direction::Ingress,
            {{"app", "backend"}},
            "production",
            {5432},
            Protocol::TCP
        });

        cluster.addPolicy(databasePolicy);

        Service backendService;

        backendService.name = "backend-service";
        backendService.nameSpace = "production";
        backendService.selector = {{"app", "backend"}};
        backendService.port = 80;
        backendService.targetPort = 8080;
        backendService.protocol = Protocol::TCP;

        cluster.createService(backendService);

        Service databaseService;

        databaseService.name = "database-service";
        databaseService.nameSpace = "production";
        databaseService.selector = {{"app", "database"}};
        databaseService.port = 5432;
        databaseService.targetPort = 5432;
        databaseService.protocol = Protocol::TCP;

        cluster.createService(databaseService);

        cluster.addIngressRoute({
            "application.example.com",
            "/api",
            "backend-service",
            "production",
            80
        });

        Pod& frontendPod = cluster.getPod(
            "production", "frontend"
        );

        Pod& backendPod = cluster.getPod(
            "production", "backend"
        );

        Pod& databasePod = cluster.getPod(
            "production", "database"
        );

        cout << "\n=== POD NETWORKING ===\n";

        auto first = cluster.evaluateConnection(
            frontendPod,
            backendPod,
            8080
        );

        auto second = cluster.evaluateConnection(
            frontendPod,
            databasePod,
            5432
        );

        auto third = cluster.evaluateConnection(
            backendPod,
            databasePod,
            5432
        );

        cout << "Frontend -> Backend: "
             << (first == Decision::Allowed ? "ALLOWED" : "DENIED")
             << '\n';

        cout << "Frontend -> Database: "
             << (second == Decision::Allowed ? "ALLOWED" : "DENIED")
             << '\n';

        cout << "Backend -> Database: "
             << (third == Decision::Allowed ? "ALLOWED" : "DENIED")
             << '\n';

        if (
            first != Decision::Allowed ||
            second != Decision::Denied ||
            third != Decision::Allowed
        ) {
            throw runtime_error("Network policy test failed.");
        }

        cout << "\n=== SERVICE COMMUNICATION ===\n";

        const Pod* endpoint = cluster.accessService(
            "production",
            "backend-service",
            frontendPod
        );

        if (!endpoint) {
            throw runtime_error("Backend Service unavailable.");
        }

        cout << "Selected endpoint: " << endpoint->id() << '\n';

        cout << "\n=== INGRESS ===\n";

        const Pod* ingressTarget = cluster.routeIngress(
            "application.example.com",
            "/api/users",
            frontendPod
        );

        if (!ingressTarget) {
            throw runtime_error("Ingress routing failed.");
        }

        cout << "Ingress destination: "
             << ingressTarget->id() << '\n';

        cout << "\n=== SERVICE VALIDATION ===\n";

        const Service& service = cluster.getService(
            "production",
            "backend-service"
        );

        if (service.endpoints.size() != 1) {
            throw runtime_error("Unexpected endpoint count.");
        }

        cout << "Endpoint count validated.\n";

        cluster.diagnostics();

        cout << "\nAll C++17 networking tests passed.\n";

        return 0;

    } catch (const exception& error) {
        cerr << "NETWORK ERROR: " << error.what() << '\n';
        return 1;
    }
}
