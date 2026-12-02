import java.util.*;
import java.util.concurrent.atomic.AtomicLong;
import java.util.stream.Collectors;

/**
 * Kubernetes Enterprise Network Governance Model
 *
 * Java 17
 *
 * Components:
 * - CNI address allocation
 * - Pod and Namespace domain models
 * - Service discovery and endpoint management
 * - NetworkPolicy evaluation
 * - Ingress routing
 * - Explicit state transitions
 * - Connectivity auditing
 * - Enterprise diagnostics
 */
public class KubernetesNetworking {

    // ========================================================
    // ENUMERATIONS
    // ========================================================

    enum Protocol {
        TCP, UDP
    }

    enum Direction {
        INGRESS, EGRESS
    }

    enum PodState {
        PENDING, RUNNING, FAILED, TERMINATED
    }

    enum ConnectionDecision {
        ALLOWED, DENIED
    }

    enum EventType {
        POD_CREATED,
        POD_DELETED,
        SERVICE_CREATED,
        POLICY_CREATED,
        CONNECTION_ALLOWED,
        CONNECTION_DENIED,
        SERVICE_ENDPOINT_UPDATED,
        INGRESS_ROUTED
    }

    // ========================================================
    // EXCEPTIONS
    // ========================================================

    static class NetworkException extends RuntimeException {
        NetworkException(String message) {
            super(message);
        }
    }

    static class ValidationException extends NetworkException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class ResourceNotFoundException extends NetworkException {
        ResourceNotFoundException(String message) {
            super(message);
        }
    }

    static class IPPoolExhaustedException extends NetworkException {
        IPPoolExhaustedException(String message) {
            super(message);
        }
    }

    // ========================================================
    // VALIDATION
    // ========================================================

    static void validateName(String name, String field) {
        if (
            name == null ||
            !name.matches("[a-z0-9]([-a-z0-9]*[a-z0-9])?")
        ) {
            throw new ValidationException("Invalid " + field);
        }

        if (name.length() > 63) {
            throw new ValidationException(field + " too long.");
        }
    }

    static void validatePort(int port) {
        if (port < 1 || port > 65535) {
            throw new ValidationException("Invalid port: " + port);
        }
    }

    // ========================================================
    // EVENT RECORD
    // ========================================================

    record NetworkEvent(
        long sequence,
        EventType type,
        String message,
        long timestamp
    ) {}

    // ========================================================
    // CNI ADDRESS POOL
    // ========================================================

    static final class CNIAddressPool {

        private final long network;
        private final long broadcast;

        private long nextAddress;

        private final Set<Long> allocated = new HashSet<>();

        CNIAddressPool(String cidr) {
            String[] parts = cidr.split("/");

            if (parts.length != 2) {
                throw new ValidationException("Invalid CIDR.");
            }

            long address = toInteger(parts[0]);
            int prefix = Integer.parseInt(parts[1]);

            if (prefix < 0 || prefix > 30) {
                throw new ValidationException(
                    "Unsupported Pod CIDR prefix."
                );
            }

            long mask = (0xFFFFFFFFL << (32 - prefix))
                & 0xFFFFFFFFL;

            network = address & mask;
            broadcast = network | (~mask & 0xFFFFFFFFL);

            nextAddress = network + 1;
        }

        private static long toInteger(String ip) {
            String[] octets = ip.split("\\.");

            if (octets.length != 4) {
                throw new ValidationException("Invalid IPv4.");
            }

            long result = 0;

            for (String octet : octets) {
                int value;

                try {
                    value = Integer.parseInt(octet);
                } catch (NumberFormatException exception) {
                    throw new ValidationException("Invalid IPv4.");
                }

                if (value < 0 || value > 255) {
                    throw new ValidationException("Invalid IPv4.");
                }

                result = (result << 8) | value;
            }

            return result;
        }

        private static String toAddress(long value) {
            return ((value >>> 24) & 255) + "." +
                   ((value >>> 16) & 255) + "." +
                   ((value >>> 8) & 255) + "." +
                   (value & 255);
        }

        synchronized String allocate() {
            if (allocated.size() >= broadcast - network - 1) {
                throw new IPPoolExhaustedException(
                    "CNI address pool exhausted."
                );
            }

            while (nextAddress < broadcast) {
                long candidate = nextAddress++;

                if (allocated.add(candidate)) {
                    return toAddress(candidate);
                }
            }

            throw new IPPoolExhaustedException(
                "No free Pod IP."
            );
        }

        synchronized void release(String ip) {
            long value = toInteger(ip);

            if (!allocated.remove(value)) {
                throw new ResourceNotFoundException(
                    "IP not allocated: " + ip
                );
            }
        }

        boolean contains(String ip) {
            long value = toInteger(ip);

            return value > network && value < broadcast;
        }

        int allocatedCount() {
            return allocated.size();
        }
    }

    // ========================================================
    // POD DOMAIN MODEL
    // ========================================================

    static final class Pod {

        private final String name;
        private final String namespace;
        private final String node;

        private final Map<String, String> labels;
        private final Map<Integer, Protocol> ports;

        private String ipAddress;
        private PodState state = PodState.PENDING;

        Pod(
            String name,
            String namespace,
            String node,
            Map<String, String> labels,
            Map<Integer, Protocol> ports
        ) {
            validateName(name, "Pod name");
            validateName(namespace, "Namespace");
            validateName(node, "Node");

            this.name = name;
            this.namespace = namespace;
            this.node = node;

            this.labels = Map.copyOf(labels);

            Map<Integer, Protocol> validatedPorts =
                new HashMap<>();

            ports.forEach((port, protocol) -> {
                validatePort(port);
                validatedPorts.put(port, Objects.requireNonNull(protocol));
            });

            this.ports = Map.copyOf(validatedPorts);
        }

        String id() {
            return namespace + "/" + name;
        }

        String getName() {
            return name;
        }

        String getNamespace() {
            return namespace;
        }

        String getIP() {
            return ipAddress;
        }

        String getNode() {
            return node;
        }

        PodState getState() {
            return state;
        }

        Map<String, String> getLabels() {
            return labels;
        }

        Map<Integer, Protocol> getPorts() {
            return ports;
        }
    }

    // ========================================================
    // LABEL SELECTOR
    // ========================================================

    static boolean matches(
        Map<String, String> labels,
        Map<String, String> selector
    ) {
        return selector.entrySet().stream().allMatch(
            entry -> Objects.equals(
                labels.get(entry.getKey()),
                entry.getValue()
            )
        );
    }

    // ========================================================
    // NETWORK POLICY RULE
    // ========================================================

    record NetworkRule(
        Direction direction,
        Map<String, String> peerLabels,
        String peerNamespace,
        Set<Integer> ports,
        Protocol protocol
    ) {
        NetworkRule {
            Objects.requireNonNull(direction);
            Objects.requireNonNull(protocol);

            peerLabels = Map.copyOf(peerLabels);
            ports = Set.copyOf(ports);

            ports.forEach(KubernetesNetworking::validatePort);
        }

        boolean matches(
            Pod source,
            Pod destination,
            int port,
            Protocol requestedProtocol
        ) {
            if (protocol != requestedProtocol) {
                return false;
            }

            if (!ports.isEmpty() && !ports.contains(port)) {
                return false;
            }

            Pod peer = direction == Direction.INGRESS
                ? source
                : destination;

            if (
                peerNamespace != null &&
                !peerNamespace.equals(peer.getNamespace())
            ) {
                return false;
            }

            return KubernetesNetworking.matches(
                peer.getLabels(),
                peerLabels
            );
        }
    }

    // ========================================================
    // NETWORK POLICY
    // ========================================================

    record NetworkPolicy(
        String name,
        String namespace,
        Map<String, String> selector,
        Set<Direction> policyTypes,
        List<NetworkRule> rules
    ) {
        NetworkPolicy {
            validateName(name, "Policy name");
            validateName(namespace, "Namespace");

            selector = Map.copyOf(selector);
            policyTypes = Set.copyOf(policyTypes);
            rules = List.copyOf(rules);

            if (policyTypes.isEmpty()) {
                throw new ValidationException(
                    "Policy types are required."
                );
            }

            for (NetworkRule rule : rules) {
                if (!policyTypes.contains(rule.direction())) {
                    throw new ValidationException(
                        "Rule direction not declared by policy."
                    );
                }
            }
        }

        boolean selects(Pod pod) {
            return (
                namespace.equals(pod.getNamespace()) &&
                KubernetesNetworking.matches(
                    pod.getLabels(),
                    selector
                )
            );
        }
    }

    // ========================================================
    // SERVICE
    // ========================================================

    static final class ClusterService {

        private final String name;
        private final String namespace;

        private final Map<String, String> selector;

        private final int port;
        private final int targetPort;

        private final Protocol protocol;

        private final Map<String, String> endpoints =
            new LinkedHashMap<>();

        ClusterService(
            String name,
            String namespace,
            Map<String, String> selector,
            int port,
            int targetPort,
            Protocol protocol
        ) {
            validateName(name, "Service name");
            validateName(namespace, "Namespace");

            validatePort(port);
            validatePort(targetPort);

            this.name = name;
            this.namespace = namespace;
            this.selector = Map.copyOf(selector);
            this.port = port;
            this.targetPort = targetPort;
            this.protocol = Objects.requireNonNull(protocol);
        }

        String getName() {
            return name;
        }

        String getNamespace() {
            return namespace;
        }

        int getPort() {
            return port;
        }

        int getTargetPort() {
            return targetPort;
        }

        Protocol getProtocol() {
            return protocol;
        }

        Map<String, String> getEndpoints() {
            return Collections.unmodifiableMap(endpoints);
        }

        String getDNSName() {
            return name + "." + namespace + ".svc.cluster.local";
        }
    }

    // ========================================================
    // INGRESS ROUTE
    // ========================================================

    record IngressRoute(
        String host,
        String path,
        String namespace,
        String serviceName,
        int servicePort
    ) {
        IngressRoute {
            if (
                host == null ||
                host.isBlank() ||
                path == null ||
                !path.startsWith("/")
            ) {
                throw new ValidationException(
                    "Invalid ingress route."
                );
            }

            validateName(namespace, "Namespace");
            validateName(serviceName, "Service name");
            validatePort(servicePort);
        }
    }

    // ========================================================
    // NETWORK AUDIT
    // ========================================================

    static final class NetworkAudit {

        private final List<NetworkEvent> events =
            new ArrayList<>();

        private final AtomicLong sequence = new AtomicLong();

        void record(EventType type, String message) {
            events.add(new NetworkEvent(
                sequence.incrementAndGet(),
                type,
                message,
                System.currentTimeMillis()
            ));
        }

        List<NetworkEvent> events() {
            return List.copyOf(events);
        }

        long count(EventType type) {
            return events.stream()
                .filter(event -> event.type() == type)
                .count();
        }
    }

    // ========================================================
    // NETWORK POLICY EVALUATOR
    // ========================================================

    static final class PolicyEvaluator {

        private final List<NetworkPolicy> policies;

        PolicyEvaluator(List<NetworkPolicy> policies) {
            this.policies = policies;
        }

        boolean evaluate(
            Pod source,
            Pod destination,
            int port,
            Protocol protocol,
            Direction direction
        ) {
            Pod target = direction == Direction.INGRESS
                ? destination
                : source;

            List<NetworkPolicy> selecting = policies.stream()
                .filter(policy ->
                    policy.policyTypes().contains(direction) &&
                    policy.selects(target)
                )
                .toList();

            // Non-isolated directions remain unrestricted.
            if (selecting.isEmpty()) {
                return true;
            }

            // Any matching allow rule across selecting policies
            // authorizes traffic for this direction.
            return selecting.stream()
                .flatMap(policy -> policy.rules().stream())
                .anyMatch(rule ->
                    rule.direction() == direction &&
                    rule.matches(source, destination, port, protocol)
                );
        }
    }

    // ========================================================
    // NETWORK SERVICE
    // ========================================================

    static final class KubernetesNetworkService {

        private final CNIAddressPool cni;

        private final Map<String, Pod> pods =
            new LinkedHashMap<>();

        private final Map<String, ClusterService> services =
            new LinkedHashMap<>();

        private final List<NetworkPolicy> policies =
            new ArrayList<>();

        private final List<IngressRoute> ingressRoutes =
            new ArrayList<>();

        private final NetworkAudit audit = new NetworkAudit();

        KubernetesNetworkService(String podCIDR) {
            cni = new CNIAddressPool(podCIDR);
        }

        private String key(String namespace, String name) {
            return namespace + "/" + name;
        }

        // ----------------------------------------------------
        // POD LIFECYCLE
        // ----------------------------------------------------

        void createPod(Pod pod) {
            if (pods.containsKey(pod.id())) {
                throw new ValidationException("Duplicate Pod.");
            }

            pod.ipAddress = cni.allocate();
            pod.state = PodState.RUNNING;

            pods.put(pod.id(), pod);

            reconcileServices();

            audit.record(
                EventType.POD_CREATED,
                pod.id() + " " + pod.ipAddress
            );
        }

        void deletePod(String namespace, String name) {
            String id = key(namespace, name);

            Pod pod = pods.remove(id);

            if (pod == null) {
                throw new ResourceNotFoundException(
                    "Pod not found: " + id
                );
            }

            cni.release(pod.ipAddress);
            pod.state = PodState.TERMINATED;

            reconcileServices();

            audit.record(EventType.POD_DELETED, id);
        }

        Pod getPod(String namespace, String name) {
            Pod pod = pods.get(key(namespace, name));

            if (pod == null) {
                throw new ResourceNotFoundException(
                    "Pod not found."
                );
            }

            return pod;
        }

        // ----------------------------------------------------
        // POLICY MANAGEMENT
        // ----------------------------------------------------

        void addPolicy(NetworkPolicy policy) {
            boolean duplicate = policies.stream().anyMatch(
                existing ->
                    existing.name().equals(policy.name()) &&
                    existing.namespace().equals(policy.namespace())
            );

            if (duplicate) {
                throw new ValidationException(
                    "Duplicate NetworkPolicy."
                );
            }

            policies.add(policy);

            audit.record(
                EventType.POLICY_CREATED,
                policy.name()
            );
        }

        // ----------------------------------------------------
        // CONNECTION EVALUATION
        // ----------------------------------------------------

        ConnectionDecision evaluate(
            Pod source,
            Pod destination,
            int port,
            Protocol protocol
        ) {
            validatePort(port);

            if (
                source.state != PodState.RUNNING ||
                destination.state != PodState.RUNNING
            ) {
                return ConnectionDecision.DENIED;
            }

            if (
                !cni.contains(source.ipAddress) ||
                !cni.contains(destination.ipAddress)
            ) {
                return ConnectionDecision.DENIED;
            }

            if (
                !Objects.equals(
                    destination.ports.get(port),
                    protocol
                )
            ) {
                return ConnectionDecision.DENIED;
            }

            if (source.id().equals(destination.id())) {
                return ConnectionDecision.ALLOWED;
            }

            PolicyEvaluator evaluator =
                new PolicyEvaluator(policies);

            boolean ingress = evaluator.evaluate(
                source,
                destination,
                port,
                protocol,
                Direction.INGRESS
            );

            boolean egress = evaluator.evaluate(
                source,
                destination,
                port,
                protocol,
                Direction.EGRESS
            );

            ConnectionDecision result =
                ingress && egress
                    ? ConnectionDecision.ALLOWED
                    : ConnectionDecision.DENIED;

            audit.record(
                result == ConnectionDecision.ALLOWED
                    ? EventType.CONNECTION_ALLOWED
                    : EventType.CONNECTION_DENIED,
                source.id() + " -> " + destination.id()
                    + ":" + port
            );

            return result;
        }

        // ----------------------------------------------------
        // SERVICE MANAGEMENT
        // ----------------------------------------------------

        void createService(ClusterService service) {
            String id = key(
                service.namespace,
                service.name
            );

            if (services.containsKey(id)) {
                throw new ValidationException("Duplicate Service.");
            }

            services.put(id, service);

            reconcileService(service);

            audit.record(
                EventType.SERVICE_CREATED,
                id
            );
        }

        ClusterService getService(
            String namespace,
            String name
        ) {
            ClusterService service =
                services.get(key(namespace, name));

            if (service == null) {
                throw new ResourceNotFoundException(
                    "Service not found."
                );
            }

            return service;
        }

        private void reconcileService(ClusterService service) {
            service.endpoints.clear();

            pods.values().stream()
                .filter(pod ->
                    pod.state == PodState.RUNNING &&
                    pod.namespace.equals(service.namespace) &&
                    matches(pod.labels, service.selector)
                )
                .filter(pod ->
                    Objects.equals(
                        pod.ports.get(service.targetPort),
                        service.protocol
                    )
                )
                .forEach(pod ->
                    service.endpoints.put(
                        pod.id(),
                        pod.ipAddress
                    )
                );

            audit.record(
                EventType.SERVICE_ENDPOINT_UPDATED,
                service.name + " endpoints="
                    + service.endpoints.size()
            );
        }

        private void reconcileServices() {
            services.values().forEach(this::reconcileService);
        }

        Optional<Pod> accessService(
            String namespace,
            String serviceName,
            Pod source
        ) {
            ClusterService service = getService(
                namespace,
                serviceName
            );

            reconcileService(service);

            return service.endpoints.keySet().stream()
                .map(pods::get)
                .filter(Objects::nonNull)
                .filter(endpoint ->
                    evaluate(
                        source,
                        endpoint,
                        service.targetPort,
                        service.protocol
                    ) == ConnectionDecision.ALLOWED
                )
                .findFirst();
        }

        // ----------------------------------------------------
        // INGRESS
        // ----------------------------------------------------

        void addIngressRoute(IngressRoute route) {
            ingressRoutes.add(route);
        }

        Optional<Pod> routeIngress(
            String host,
            String path,
            Pod source
        ) {
            Optional<IngressRoute> selected =
                ingressRoutes.stream()
                    .filter(route ->
                        route.host().equals(host) &&
                        path.startsWith(route.path())
                    )
                    .max(
                        Comparator.comparingInt(
                            route -> route.path().length()
                        )
                    );

            if (selected.isEmpty()) {
                return Optional.empty();
            }

            IngressRoute route = selected.get();

            ClusterService service = getService(
                route.namespace(),
                route.serviceName()
            );

            if (service.port != route.servicePort()) {
                return Optional.empty();
            }

            Optional<Pod> destination = accessService(
                route.namespace(),
                route.serviceName(),
                source
            );

            destination.ifPresent(pod ->
                audit.record(
                    EventType.INGRESS_ROUTED,
                    host + path + " -> " + pod.id()
                )
            );

            return destination;
        }

        // ----------------------------------------------------
        // DIAGNOSTICS
        // ----------------------------------------------------

        void diagnostics() {
            reconcileServices();

            System.out.println("\n=== NETWORK DIAGNOSTICS ===");

            System.out.println("Pods: " + pods.size());

            System.out.println(
                "Running Pods: " +
                pods.values().stream()
                    .filter(pod -> pod.state == PodState.RUNNING)
                    .count()
            );

            System.out.println("Services: " + services.size());
            System.out.println("Policies: " + policies.size());

            System.out.println(
                "Allocated IP addresses: " +
                cni.allocatedCount()
            );

            List<String> unavailable = services.values()
                .stream()
                .filter(service -> service.endpoints.isEmpty())
                .map(service -> service.name)
                .toList();

            System.out.println(
                "Services without endpoints: " + unavailable
            );

            System.out.println(
                "Allowed connections: " +
                audit.count(EventType.CONNECTION_ALLOWED)
            );

            System.out.println(
                "Denied connections: " +
                audit.count(EventType.CONNECTION_DENIED)
            );
        }

        List<NetworkEvent> getEvents() {
            return audit.events();
        }
    }

    // ========================================================
    // EXECUTABLE ENTERPRISE SCENARIO
    // ========================================================

    public static void main(String[] args) {

        try {
            KubernetesNetworkService cluster =
                new KubernetesNetworkService("10.244.0.0/24");

            Pod frontend = new Pod(
                "frontend",
                "production",
                "worker-01",
                Map.of("app", "frontend", "tier", "web"),
                Map.of(3000, Protocol.TCP)
            );

            Pod backend = new Pod(
                "backend",
                "production",
                "worker-02",
                Map.of("app", "backend", "tier", "application"),
                Map.of(8080, Protocol.TCP)
            );

            Pod database = new Pod(
                "database",
                "production",
                "worker-03",
                Map.of("app", "database", "tier", "data"),
                Map.of(5432, Protocol.TCP)
            );

            cluster.createPod(frontend);
            cluster.createPod(backend);
            cluster.createPod(database);

            // Backend ingress policy.
            NetworkPolicy backendPolicy = new NetworkPolicy(
                "backend-ingress",
                "production",
                Map.of("app", "backend"),
                Set.of(Direction.INGRESS),
                List.of(
                    new NetworkRule(
                        Direction.INGRESS,
                        Map.of("app", "frontend"),
                        "production",
                        Set.of(8080),
                        Protocol.TCP
                    )
                )
            );

            cluster.addPolicy(backendPolicy);

            // Database ingress policy.
            NetworkPolicy databasePolicy = new NetworkPolicy(
                "database-ingress",
                "production",
                Map.of("app", "database"),
                Set.of(Direction.INGRESS),
                List.of(
                    new NetworkRule(
                        Direction.INGRESS,
                        Map.of("app", "backend"),
                        "production",
                        Set.of(5432),
                        Protocol.TCP
                    )
                )
            );

            cluster.addPolicy(databasePolicy);

            // Backend Service.
            cluster.createService(
                new ClusterService(
                    "backend-service",
                    "production",
                    Map.of("app", "backend"),
                    80,
                    8080,
                    Protocol.TCP
                )
            );

            // Database Service.
            cluster.createService(
                new ClusterService(
                    "database-service",
                    "production",
                    Map.of("app", "database"),
                    5432,
                    5432,
                    Protocol.TCP
                )
            );

            // Ingress route.
            cluster.addIngressRoute(
                new IngressRoute(
                    "application.example.com",
                    "/api",
                    "production",
                    "backend-service",
                    80
                )
            );

            System.out.println("\n=== CONNECTIVITY ===");

            ConnectionDecision frontendBackend =
                cluster.evaluate(
                    frontend,
                    backend,
                    8080,
                    Protocol.TCP
                );

            ConnectionDecision frontendDatabase =
                cluster.evaluate(
                    frontend,
                    database,
                    5432,
                    Protocol.TCP
                );

            ConnectionDecision backendDatabase =
                cluster.evaluate(
                    backend,
                    database,
                    5432,
                    Protocol.TCP
                );

            System.out.println(
                "Frontend -> Backend: " + frontendBackend
            );

            System.out.println(
                "Frontend -> Database: " + frontendDatabase
            );

            System.out.println(
                "Backend -> Database: " + backendDatabase
            );

            if (
                frontendBackend != ConnectionDecision.ALLOWED ||
                frontendDatabase != ConnectionDecision.DENIED ||
                backendDatabase != ConnectionDecision.ALLOWED
            ) {
                throw new NetworkException(
                    "Connectivity validation failed."
                );
            }

            System.out.println("\n=== SERVICE DISCOVERY ===");

            ClusterService service = cluster.getService(
                "production",
                "backend-service"
            );

            System.out.println(service.getDNSName());

            Optional<Pod> endpoint = cluster.accessService(
                "production",
                "backend-service",
                frontend
            );

            if (endpoint.isEmpty()) {
                throw new NetworkException(
                    "Backend Service unavailable."
                );
            }

            System.out.println(
                "Selected endpoint: " + endpoint.get().id()
            );

            System.out.println("\n=== INGRESS ROUTING ===");

            Optional<Pod> ingressTarget = cluster.routeIngress(
                "application.example.com",
                "/api/users",
                frontend
            );

            if (ingressTarget.isEmpty()) {
                throw new NetworkException(
                    "Ingress routing failed."
                );
            }

            System.out.println(
                "Destination: " + ingressTarget.get().id()
            );

            System.out.println("\n=== NETWORK EVENTS ===");

            cluster.getEvents().forEach(System.out::println);

            cluster.diagnostics();

            System.out.println(
                "\nAll Java 17 networking tests passed."
            );

        } catch (NetworkException exception) {
            System.err.println(
                "NETWORK ERROR: " + exception.getMessage()
            );

            System.exit(1);
        }
    }
}
