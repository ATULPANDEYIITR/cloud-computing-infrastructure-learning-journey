import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;
import java.util.regex.Pattern;

/*
 * Kubernetes Services enterprise networking model.
 * Java 17 | Standard library only.
 *
 * Includes ClusterIP, NodePort, LoadBalancer,
 * service discovery, DNS, endpoint reconciliation,
 * governance validation and routing.
 */

public class KubernetesServices {

    enum ServiceType {
        CLUSTER_IP,
        NODE_PORT,
        LOAD_BALANCER
    }

    enum ServiceState {
        PENDING,
        ACTIVE,
        FAILED
    }

    enum Protocol {
        TCP,
        UDP
    }

    static class KubernetesException extends RuntimeException {
        KubernetesException(String message) {
            super(message);
        }
    }

    static class ValidationException extends KubernetesException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class NotFoundException extends KubernetesException {
        NotFoundException(String message) {
            super(message);
        }
    }

    static class EndpointUnavailableException
            extends KubernetesException {
        EndpointUnavailableException(String message) {
            super(message);
        }
    }

    static class PortConflictException extends KubernetesException {
        PortConflictException(String message) {
            super(message);
        }
    }

    static final Pattern DNS_LABEL =
            Pattern.compile(
                    "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$"
            );

    static void validateName(String name) {
        if (
                name == null ||
                name.length() > 63 ||
                !DNS_LABEL.matcher(name).matches()
        ) {
            throw new ValidationException(
                    "Invalid Kubernetes DNS label: " + name
            );
        }
    }

    static void validatePort(int port) {
        if (port < 1 || port > 65535) {
            throw new ValidationException("Invalid port: " + port);
        }
    }

    record ServicePort(
            String name,
            int port,
            int targetPort,
            Protocol protocol,
            Integer nodePort
    ) {
        ServicePort {
            validateName(name);
            validatePort(port);
            validatePort(targetPort);

            Objects.requireNonNull(protocol);

            if (nodePort != null) {
                validatePort(nodePort);

                if (nodePort < 30000 || nodePort > 32767) {
                    throw new ValidationException(
                            "NodePort must be between 30000 and 32767"
                    );
                }
            }
        }
    }

    static final class Pod {
        private final String name;
        private final String namespace;
        private final String ip;
        private final Map<String, String> labels;
        private final Map<String, Integer> ports;
        private volatile boolean ready;

        Pod(
                String name,
                String namespace,
                String ip,
                Map<String, String> labels,
                Map<String, Integer> ports,
                boolean ready
        ) {
            validateName(name);
            validateName(namespace);
            validatePrivateIP(ip);

            this.name = name;
            this.namespace = namespace;
            this.ip = ip;
            this.labels = Map.copyOf(labels);
            this.ports = Map.copyOf(ports);
            this.ready = ready;

            this.ports.values().forEach(KubernetesServices::validatePort);
        }

        String key() {
            return namespace + "/" + name;
        }

        String name() {
            return name;
        }

        String namespace() {
            return namespace;
        }

        String ip() {
            return ip;
        }

        boolean ready() {
            return ready;
        }

        void setReady(boolean ready) {
            this.ready = ready;
        }

        Map<String, String> labels() {
            return labels;
        }

        Map<String, Integer> ports() {
            return ports;
        }
    }

    static void validatePrivateIP(String ip) {
        if (ip == null || !ip.matches(
                "^(10\\.|192\\.168\\.|172\\.(1[6-9]|2[0-9]|3[01])\\.).*"
        )) {
            throw new ValidationException(
                    "Expected private IPv4 address: " + ip
            );
        }

        String[] parts = ip.split("\\.");

        if (parts.length != 4) {
            throw new ValidationException("Invalid IPv4 address");
        }

        try {
            for (String part : parts) {
                int value = Integer.parseInt(part);

                if (value < 0 || value > 255) {
                    throw new ValidationException("Invalid IPv4 octet");
                }
            }
        } catch (NumberFormatException error) {
            throw new ValidationException("Invalid IPv4 address");
        }
    }

    static final class Service {
        private final String name;
        private final String namespace;
        private final Map<String, String> selector;
        private final ServiceType type;
        private final List<ServicePort> ports;

        private final Set<String> endpoints =
                new TreeSet<>();

        private String clusterIP;
        private String externalIP;
        private ServiceState state = ServiceState.PENDING;

        Service(
                String name,
                String namespace,
                Map<String, String> selector,
                ServiceType type,
                List<ServicePort> ports
        ) {
            validateName(name);
            validateName(namespace);

            if (selector == null || selector.isEmpty()) {
                throw new ValidationException("Selector is required");
            }

            if (ports == null || ports.isEmpty()) {
                throw new ValidationException("Service ports required");
            }

            this.name = name;
            this.namespace = namespace;
            this.selector = Map.copyOf(selector);
            this.type = Objects.requireNonNull(type);
            this.ports = List.copyOf(ports);

            Set<String> portNames = new HashSet<>();

            for (ServicePort port : ports) {
                if (!portNames.add(port.name())) {
                    throw new ValidationException(
                            "Duplicate Service port name"
                    );
                }

                if (
                        type == ServiceType.CLUSTER_IP &&
                        port.nodePort() != null
                ) {
                    throw new ValidationException(
                            "ClusterIP cannot declare NodePort"
                    );
                }

                if (
                        type != ServiceType.CLUSTER_IP &&
                        port.nodePort() == null
                ) {
                    throw new ValidationException(
                            "External Service type requires NodePort"
                    );
                }
            }
        }

        String key() {
            return namespace + "/" + name;
        }

        String dnsName() {
            return name + "." + namespace + ".svc.cluster.local";
        }

        String name() {
            return name;
        }

        String namespace() {
            return namespace;
        }

        String clusterIP() {
            return clusterIP;
        }

        String externalIP() {
            return externalIP;
        }

        ServiceType type() {
            return type;
        }

        ServiceState state() {
            return state;
        }

        Set<String> endpoints() {
            return Collections.unmodifiableSet(endpoints);
        }

        List<ServicePort> ports() {
            return ports;
        }
    }

    static final class IPAllocator {
        private final String prefix;
        private final int start;
        private final int end;

        private final Set<String> allocated =
                ConcurrentHashMap.newKeySet();

        IPAllocator(String prefix, int start, int end) {
            this.prefix = prefix;
            this.start = start;
            this.end = end;
        }

        synchronized String allocate() {
            for (int i = start; i <= end; i++) {
                String ip = prefix + i;

                if (allocated.add(ip)) {
                    return ip;
                }
            }

            throw new KubernetesException("IP pool exhausted");
        }

        synchronized void release(String ip) {
            allocated.remove(ip);
        }
    }

    static final class DNSRegistry {
        private final Map<String, String> records =
                new ConcurrentHashMap<>();

        void register(Service service) {
            records.put(service.dnsName(), service.clusterIP);
            records.put(
                    service.name + "." + service.namespace,
                    service.clusterIP
            );
        }

        void unregister(Service service) {
            records.remove(service.dnsName());
            records.remove(
                    service.name + "." + service.namespace
            );
        }

        String resolve(String hostname) {
            String address = records.get(hostname);

            if (address == null) {
                throw new NotFoundException(
                        "DNS record not found: " + hostname
                );
            }

            return address;
        }
    }

    record ConnectionResult(
            String service,
            String serviceIP,
            int servicePort,
            String pod,
            String podIP,
            int targetPort,
            String status
    ) {}

    static final class KubernetesCluster {

        private final Map<String, Pod> pods =
                new ConcurrentHashMap<>();

        private final Map<String, Service> services =
                new ConcurrentHashMap<>();

        private final Map<Integer, String> nodePorts =
                new ConcurrentHashMap<>();

        private final Map<String, AtomicLong> counters =
                new ConcurrentHashMap<>();

        private final Set<String> nodes = Set.of(
                "192.168.1.10",
                "192.168.1.11"
        );

        private final IPAllocator clusterIPs =
                new IPAllocator("10.96.0.", 1, 254);

        private final IPAllocator externalIPs =
                new IPAllocator("203.0.113.", 1, 14);

        private final DNSRegistry dns = new DNSRegistry();

        void addPod(Pod pod) {
            Pod existing = pods.putIfAbsent(pod.key(), pod);

            if (existing != null) {
                throw new ValidationException("Pod already exists");
            }

            for (Pod current : pods.values()) {
                if (
                        current != pod &&
                        current.ip().equals(pod.ip())
                ) {
                    pods.remove(pod.key());
                    throw new ValidationException("Duplicate Pod IP");
                }
            }

            reconcileNamespace(pod.namespace());
        }

        void setReadiness(
                String name,
                String namespace,
                boolean ready
        ) {
            Pod pod = pods.get(namespace + "/" + name);

            if (pod == null) {
                throw new NotFoundException("Pod not found");
            }

            pod.setReady(ready);
            reconcileNamespace(namespace);
        }

        void reconcileNamespace(String namespace) {
            services.values().stream()
                    .filter(s -> s.namespace.equals(namespace))
                    .forEach(this::reconcile);
        }

        private boolean matches(Pod pod, Service service) {
            return pod.namespace().equals(service.namespace)
                    && pod.ready()
                    && service.selector.entrySet()
                    .stream()
                    .allMatch(entry ->
                            entry.getValue().equals(
                                    pod.labels().get(entry.getKey())
                            )
                    );
        }

        private void reconcile(Service service) {
            Set<String> endpoints = new TreeSet<>();

            for (Pod pod : pods.values()) {
                if (matches(pod, service)) {
                    endpoints.add(pod.ip());
                }
            }

            synchronized (service) {
                service.endpoints.clear();
                service.endpoints.addAll(endpoints);

                service.state = endpoints.isEmpty()
                        ? ServiceState.PENDING
                        : ServiceState.ACTIVE;
            }
        }

        void createService(Service service) {
            if (services.containsKey(service.key())) {
                throw new ValidationException("Service already exists");
            }

            List<Integer> reservedPorts = new ArrayList<>();

            try {
                for (ServicePort port : service.ports) {
                    if (port.nodePort() == null) {
                        continue;
                    }

                    String previous = nodePorts.putIfAbsent(
                            port.nodePort(),
                            service.key()
                    );

                    if (previous != null) {
                        throw new PortConflictException(
                                "NodePort conflict: " + port.nodePort()
                        );
                    }

                    reservedPorts.add(port.nodePort());
                }

                service.clusterIP = clusterIPs.allocate();

                if (service.type == ServiceType.LOAD_BALANCER) {
                    service.externalIP = externalIPs.allocate();
                }

                reconcile(service);

                Service previous = services.putIfAbsent(
                        service.key(),
                        service
                );

                if (previous != null) {
                    throw new ValidationException("Concurrent Service creation");
                }

                dns.register(service);

            } catch (RuntimeException error) {
                reservedPorts.forEach(nodePorts::remove);

                if (service.clusterIP != null) {
                    clusterIPs.release(service.clusterIP);
                    service.clusterIP = null;
                }

                if (service.externalIP != null) {
                    externalIPs.release(service.externalIP);
                    service.externalIP = null;
                }

                throw error;
            }
        }

        Service getService(String name, String namespace) {
            Service service = services.get(namespace + "/" + name);

            if (service == null) {
                throw new NotFoundException(
                        "Service not found: " + name
                );
            }

            return service;
        }

        private ServicePort getPort(
                Service service,
                int portNumber
        ) {
            return service.ports.stream()
                    .filter(p -> p.port() == portNumber)
                    .findFirst()
                    .orElseThrow(() ->
                            new ValidationException(
                                    "Service port not exposed"
                            )
                    );
        }

        private Pod selectEndpoint(Service service) {
            List<String> endpoints;

            synchronized (service) {
                endpoints = new ArrayList<>(service.endpoints);
            }

            if (endpoints.isEmpty()) {
                throw new EndpointUnavailableException(
                        "No healthy endpoints: " + service.key()
                );
            }

            AtomicLong counter = counters.computeIfAbsent(
                    service.key(),
                    key -> new AtomicLong(0)
            );

            int index = (int) (
                    counter.getAndIncrement() % endpoints.size()
            );

            String selectedIP = endpoints.get(index);

            return pods.values().stream()
                    .filter(p -> p.ip().equals(selectedIP) && p.ready())
                    .findFirst()
                    .orElseThrow(() ->
                            new EndpointUnavailableException(
                                    "Endpoint disappeared"
                            )
                    );
        }

        ConnectionResult connect(
                String name,
                String namespace,
                int portNumber
        ) {
            Service service = getService(name, namespace);
            ServicePort port = getPort(service, portNumber);
            Pod pod = selectEndpoint(service);

            if (!pod.ports().containsValue(port.targetPort())) {
                throw new EndpointUnavailableException(
                        "Target port unavailable on Pod"
                );
            }

            return new ConnectionResult(
                    service.dnsName(),
                    service.clusterIP,
                    port.port(),
                    pod.name(),
                    pod.ip(),
                    port.targetPort(),
                    "CONNECTED"
            );
        }

        ConnectionResult connectNodePort(
                String nodeIP,
                int nodePort
        ) {
            if (!nodes.contains(nodeIP)) {
                throw new ValidationException("Unknown node IP");
            }

            String key = nodePorts.get(nodePort);

            if (key == null) {
                throw new NotFoundException("NodePort not found");
            }

            String[] parts = key.split("/", 2);

            Service service = getService(parts[1], parts[0]);

            ServicePort port = service.ports.stream()
                    .filter(p -> Objects.equals(
                            p.nodePort(), nodePort
                    ))
                    .findFirst()
                    .orElseThrow(() ->
                            new NotFoundException("Port mapping missing")
                    );

            Pod pod = selectEndpoint(service);

            if (!pod.ports().containsValue(port.targetPort())) {
                throw new EndpointUnavailableException(
                        "Backend target port unavailable"
                );
            }

            return new ConnectionResult(
                    service.dnsName(),
                    service.clusterIP,
                    port.port(),
                    pod.name(),
                    pod.ip(),
                    port.targetPort(),
                    "CONNECTED"
            );
        }

        ConnectionResult connectLoadBalancer(
                String externalIP,
                int servicePort
        ) {
            Service service = services.values().stream()
                    .filter(s ->
                            s.type == ServiceType.LOAD_BALANCER
                                    && externalIP.equals(s.externalIP)
                    )
                    .findFirst()
                    .orElseThrow(() ->
                            new NotFoundException(
                                    "LoadBalancer IP not found"
                            )
                    );

            return connect(
                    service.name,
                    service.namespace,
                    servicePort
            );
        }

        void deleteService(String name, String namespace) {
            Service service = getService(name, namespace);

            dns.unregister(service);

            for (ServicePort port : service.ports) {
                if (port.nodePort() != null) {
                    nodePorts.remove(port.nodePort());
                }
            }

            clusterIPs.release(service.clusterIP);

            if (service.externalIP != null) {
                externalIPs.release(service.externalIP);
            }

            counters.remove(service.key());
            services.remove(service.key());
        }

        DNSRegistry dns() {
            return dns;
        }

        void printReport() {
            System.out.println("\nSERVICE INVENTORY");

            services.values().stream()
                    .sorted(Comparator.comparing(Service::key))
                    .forEach(service -> {
                        System.out.println(
                                "\nName: " + service.key()
                                        + "\nType: " + service.type()
                                        + "\nClusterIP: " + service.clusterIP()
                                        + "\nExternalIP: " + service.externalIP()
                                        + "\nDNS: " + service.dnsName()
                                        + "\nState: " + service.state()
                                        + "\nEndpoints: " + service.endpoints()
                        );
                    });
        }
    }

    public static void main(String[] args) {

        try {
            KubernetesCluster cluster = new KubernetesCluster();

            cluster.addPod(new Pod(
                    "api-1",
                    "production",
                    "10.244.1.10",
                    Map.of("app", "api", "tier", "backend"),
                    Map.of("http", 8080),
                    true
            ));

            cluster.addPod(new Pod(
                    "api-2",
                    "production",
                    "10.244.2.10",
                    Map.of("app", "api", "tier", "backend"),
                    Map.of("http", 8080),
                    true
            ));

            cluster.addPod(new Pod(
                    "frontend-1",
                    "production",
                    "10.244.1.20",
                    Map.of("app", "frontend"),
                    Map.of("http", 3000),
                    true
            ));

            cluster.createService(new Service(
                    "api",
                    "production",
                    Map.of("app", "api"),
                    ServiceType.CLUSTER_IP,
                    List.of(
                            new ServicePort(
                                    "http", 80, 8080,
                                    Protocol.TCP, null
                            )
                    )
            ));

            cluster.createService(new Service(
                    "frontend",
                    "production",
                    Map.of("app", "frontend"),
                    ServiceType.NODE_PORT,
                    List.of(
                            new ServicePort(
                                    "http", 80, 3000,
                                    Protocol.TCP, 30080
                            )
                    )
            ));

            cluster.createService(new Service(
                    "public-api",
                    "production",
                    Map.of("app", "api"),
                    ServiceType.LOAD_BALANCER,
                    List.of(
                            new ServicePort(
                                    "https", 443, 8080,
                                    Protocol.TCP, 30443
                            )
                    )
            ));

            System.out.println("\nCLUSTERIP");

            System.out.println(
                    cluster.connect("api", "production", 80)
            );

            System.out.println("\nNODEPORT");

            System.out.println(
                    cluster.connectNodePort(
                            "192.168.1.10", 30080
                    )
            );

            System.out.println("\nDNS DISCOVERY");

            System.out.println(
                    cluster.dns().resolve(
                            "api.production.svc.cluster.local"
                    )
            );

            System.out.println("\nLOADBALANCER");

            Service publicService = cluster.getService(
                    "public-api", "production"
            );

            System.out.println(
                    cluster.connectLoadBalancer(
                            publicService.externalIP(), 443
                    )
            );

            System.out.println("\nREADINESS UPDATE");

            cluster.setReadiness(
                    "api-1", "production", false
            );

            cluster.printReport();

            System.out.println("\nFAILURE HANDLING");

            cluster.setReadiness(
                    "api-2", "production", false
            );

            try {
                cluster.connect("api", "production", 80);
            } catch (EndpointUnavailableException error) {
                System.out.println(
                        "Expected failure: " + error.getMessage()
                );
            }

            System.out.println("\nALL OPERATIONS COMPLETED");

        } catch (KubernetesException error) {
            System.err.println("KUBERNETES ERROR: " + error.getMessage());
            System.exit(1);
        }
    }
}
