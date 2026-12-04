import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;
import java.util.Set;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.stream.Collectors;

/*
 * Enterprise Kubernetes Multi-Service Application
 *
 * Java 17
 * No third-party dependencies.
 *
 * Compile:
 * javac KubernetesEnterprise.java
 *
 * Run:
 * java KubernetesEnterprise
 */

public class KubernetesEnterprise {

    enum PodPhase {
        PENDING,
        RUNNING,
        FAILED,
        TERMINATED
    }

    enum ServiceType {
        CLUSTER_IP,
        NODE_PORT,
        LOAD_BALANCER
    }

    enum AccessMode {
        READ_WRITE_ONCE,
        READ_ONLY_MANY,
        READ_WRITE_MANY
    }

    static class KubernetesException extends RuntimeException {
        KubernetesException(String message) {
            super(message);
        }
    }

    record ResourceRequirements(
        int cpuRequest,
        int memoryRequest,
        int cpuLimit,
        int memoryLimit
    ) {
        ResourceRequirements {
            if (cpuRequest <= 0 || memoryRequest <= 0 ||
                cpuLimit <= 0 || memoryLimit <= 0) {
                throw new KubernetesException(
                    "Resource values must be positive."
                );
            }

            if (cpuRequest > cpuLimit ||
                memoryRequest > memoryLimit) {
                throw new KubernetesException(
                    "Resource request cannot exceed its limit."
                );
            }
        }
    }

    record ContainerSpec(
        String name,
        String image,
        int port,
        ResourceRequirements resources
    ) {
        ContainerSpec {
            requireName(name, "container");
            Objects.requireNonNull(image);
            Objects.requireNonNull(resources);

            validatePort(port);

            if (image.isBlank()) {
                throw new KubernetesException("Image is required.");
            }

            if (image.endsWith(":latest")) {
                System.err.println(
                    "Warning: mutable image tag for " + name
                );
            }
        }
    }

    static final class Pod {
        private final String id;
        private final ContainerSpec container;
        private PodPhase phase;
        private boolean ready;
        private int restarts;

        Pod(String id, ContainerSpec container) {
            this.id = id;
            this.container = container;
            this.phase = PodPhase.PENDING;
            this.ready = false;
            this.restarts = 0;
        }

        void start() {
            phase = PodPhase.RUNNING;
            ready = true;
        }

        void fail() {
            phase = PodPhase.FAILED;
            ready = false;
            restarts++;
        }

        boolean isHealthy() {
            return phase == PodPhase.RUNNING && ready;
        }

        String id() {
            return id;
        }

        int restarts() {
            return restarts;
        }

        PodPhase phase() {
            return phase;
        }

        ContainerSpec container() {
            return container;
        }
    }

    static final class Deployment {
        private final String name;
        private final ContainerSpec container;
        private final Map<String, Pod> pods = new LinkedHashMap<>();
        private int sequence;

        Deployment(
            String name,
            ContainerSpec container,
            int replicas
        ) {
            requireName(name, "deployment");

            if (replicas < 1) {
                throw new KubernetesException(
                    "At least one replica is required."
                );
            }

            this.name = name;
            this.container = Objects.requireNonNull(container);

            scale(replicas);
        }

        private Pod createPod() {
            String id = name + "-" + (++sequence);

            Pod pod = new Pod(id, container);
            pod.start();

            pods.put(id, pod);
            return pod;
        }

        synchronized void scale(int replicas) {
            if (replicas < 1) {
                throw new KubernetesException(
                    "Replica count must be positive."
                );
            }

            while (pods.size() < replicas) {
                createPod();
            }

            if (pods.size() > replicas) {
                List<String> ids = new ArrayList<>(pods.keySet());

                for (int i = ids.size() - 1; i >= replicas; i--) {
                    pods.remove(ids.get(i));
                }
            }
        }

        synchronized void failPod(String id) {
            Pod pod = pods.get(id);

            if (pod == null) {
                throw new KubernetesException("Unknown pod: " + id);
            }

            pod.fail();
        }

        synchronized void reconcile() {
            List<String> failed = pods.values()
                .stream()
                .filter(pod -> pod.phase() == PodPhase.FAILED)
                .map(Pod::id)
                .toList();

            for (String id : failed) {
                pods.remove(id);
            }

            // Recreate failed pods to preserve the desired count.
            while (pods.size() < desiredReplicas) {
                createPod();
            }
        }

        synchronized int desiredReplicas() {
            return pods.size() + (int) pods.values()
                .stream()
                .filter(pod -> pod.phase() == PodPhase.FAILED)
                .count();
        }

        synchronized int readyReplicas() {
            return (int) pods.values()
                .stream()
                .filter(Pod::isHealthy)
                .count();
        }

        synchronized List<String> endpoints() {
            return pods.values()
                .stream()
                .filter(Pod::isHealthy)
                .map(Pod::id)
                .toList();
        }

        synchronized List<Pod> getPods() {
            return List.copyOf(pods.values());
        }

        String name() {
            return name;
        }

        synchronized void report() {
            System.out.println(
                name +
                " desired=" + desiredReplicas() +
                " ready=" + readyReplicas() +
                " endpoints=" + endpoints()
            );
        }
    }

    record Service(
        String name,
        String deploymentName,
        int port,
        int targetPort,
        ServiceType type
    ) {
        Service {
            requireName(name, "service");
            requireName(deploymentName, "deployment");

            validatePort(port);
            validatePort(targetPort);

            Objects.requireNonNull(type);
        }
    }

    record PersistentVolumeClaim(
        String name,
        int capacityGi,
        AccessMode accessMode,
        String storageClass
    ) {
        PersistentVolumeClaim {
            requireName(name, "PVC");

            if (capacityGi <= 0) {
                throw new KubernetesException(
                    "Storage capacity must be positive."
                );
            }

            Objects.requireNonNull(accessMode);

            if (storageClass == null || storageClass.isBlank()) {
                throw new KubernetesException(
                    "Storage class is required."
                );
            }
        }
    }

    static final class SecretStore {
        private final Map<String, Map<String, String>> values =
            new HashMap<>();

        synchronized void create(
            String name,
            Map<String, String> secret
        ) {
            requireName(name, "secret");

            if (secret == null || secret.isEmpty()) {
                throw new KubernetesException(
                    "Secret cannot be empty."
                );
            }

            if (values.containsKey(name)) {
                throw new KubernetesException(
                    "Secret already exists."
                );
            }

            secret.forEach((key, value) -> {
                if (key == null || key.isBlank() ||
                    value == null || value.isBlank()) {
                    throw new KubernetesException(
                        "Invalid secret entry."
                    );
                }
            });

            values.put(
                name,
                Collections.unmodifiableMap(
                    new HashMap<>(secret)
                )
            );
        }

        synchronized Optional<String> get(
            String name,
            String key
        ) {
            return Optional.ofNullable(values.get(name))
                .map(secret -> secret.get(key));
        }

        synchronized Map<String, String> masked(String name) {
            Map<String, String> secret = values.get(name);

            if (secret == null) {
                throw new KubernetesException("Secret not found.");
            }

            return secret.keySet().stream().collect(
                Collectors.toUnmodifiableMap(
                    key -> key,
                    key -> "********"
                )
            );
        }
    }

    record IngressRule(
        String hostname,
        String path,
        String serviceName,
        int servicePort
    ) {
        IngressRule {
            if (hostname == null || hostname.isBlank()) {
                throw new KubernetesException("Hostname is required.");
            }

            if (path == null || !path.startsWith("/")) {
                throw new KubernetesException("Invalid ingress path.");
            }

            requireName(serviceName, "service");
            validatePort(servicePort);
        }
    }

    static final class IngressController {
        private final List<IngressRule> rules = new ArrayList<>();

        synchronized void register(IngressRule rule) {
            boolean duplicate = rules.stream().anyMatch(
                existing ->
                    existing.hostname().equals(rule.hostname()) &&
                    existing.path().equals(rule.path())
            );

            if (duplicate) {
                throw new KubernetesException(
                    "Duplicate ingress route."
                );
            }

            rules.add(rule);
        }

        synchronized Optional<IngressRule> resolve(
            String hostname,
            String requestPath
        ) {
            return rules.stream()
                .filter(rule ->
                    rule.hostname().equals(hostname) &&
                    (
                        rule.path().equals("/") ||
                        requestPath.equals(rule.path()) ||
                        requestPath.startsWith(
                            rule.path().endsWith("/")
                                ? rule.path()
                                : rule.path() + "/"
                        )
                    )
                )
                .max(Comparator.comparingInt(
                    rule -> rule.path().length()
                ));
        }

        synchronized List<IngressRule> rules() {
            return List.copyOf(rules);
        }
    }

    record ScalingDecision(
        String deployment,
        int previousReplicas,
        int desiredReplicas,
        double observedCPU
    ) {}

    static final class HorizontalPodAutoscaler {
        private final String deploymentName;
        private final int minimum;
        private final int maximum;
        private final int targetCPU;

        HorizontalPodAutoscaler(
            String deploymentName,
            int minimum,
            int maximum,
            int targetCPU
        ) {
            this.deploymentName = deploymentName;
            this.minimum = minimum;
            this.maximum = maximum;
            this.targetCPU = targetCPU;

            if (minimum < 1 || maximum < minimum ||
                targetCPU < 1 || targetCPU > 100) {
                throw new KubernetesException(
                    "Invalid autoscaling policy."
                );
            }
        }

        ScalingDecision evaluate(
            Deployment deployment,
            double observedCPU
        ) {
            if (!Double.isFinite(observedCPU) || observedCPU < 0) {
                throw new KubernetesException(
                    "Invalid CPU metric."
                );
            }

            int current = deployment.desiredReplicas();

            int desired = (int) Math.ceil(
                current * observedCPU / targetCPU
            );

            desired = Math.max(
                minimum,
                Math.min(maximum, desired)
            );

            return new ScalingDecision(
                deploymentName,
                current,
                desired,
                observedCPU
            );
        }
    }

    static final class DeploymentService {
        private final Map<String, Deployment> deployments =
            new LinkedHashMap<>();

        synchronized void register(Deployment deployment) {
            if (deployments.containsKey(deployment.name())) {
                throw new KubernetesException(
                    "Duplicate deployment."
                );
            }

            deployments.put(deployment.name(), deployment);
        }

        synchronized Deployment get(String name) {
            Deployment deployment = deployments.get(name);

            if (deployment == null) {
                throw new KubernetesException(
                    "Deployment not found: " + name
                );
            }

            return deployment;
        }

        CompletableFuture<Void> reconcileAsync(
            Deployment deployment,
            ExecutorService executor
        ) {
            return CompletableFuture.runAsync(
                deployment::reconcile,
                executor
            );
        }

        synchronized List<Deployment> all() {
            return List.copyOf(deployments.values());
        }
    }

    static final class KubernetesPlatform {
        private final String namespace;
        private final DeploymentService deploymentService =
            new DeploymentService();

        private final Map<String, Service> services =
            new LinkedHashMap<>();

        private final Map<String, PersistentVolumeClaim> storage =
            new LinkedHashMap<>();

        private final SecretStore secrets = new SecretStore();
        private final IngressController ingress =
            new IngressController();

        KubernetesPlatform(String namespace) {
            requireName(namespace, "namespace");
            this.namespace = namespace;
        }

        void deploy(Deployment deployment) {
            deploymentService.register(deployment);
        }

        void addService(Service service) {
            deploymentService.get(service.deploymentName());

            if (services.putIfAbsent(service.name(), service) != null) {
                throw new KubernetesException(
                    "Duplicate service."
                );
            }
        }

        void addStorage(PersistentVolumeClaim claim) {
            if (storage.putIfAbsent(claim.name(), claim) != null) {
                throw new KubernetesException(
                    "Duplicate storage claim."
                );
            }
        }

        void addIngress(IngressRule rule) {
            Service service = services.get(rule.serviceName());

            if (service == null ||
                service.port() != rule.servicePort()) {
                throw new KubernetesException(
                    "Ingress service reference is invalid."
                );
            }

            ingress.register(rule);
        }

        void addSecret(
            String name,
            Map<String, String> values
        ) {
            secrets.create(name, values);
        }

        void scale(
            HorizontalPodAutoscaler scaler,
            double observedCPU
        ) {
            Deployment deployment =
                deploymentService.get(scaler.deploymentName);

            ScalingDecision decision =
                scaler.evaluate(deployment, observedCPU);

            deployment.scale(decision.desiredReplicas());

            System.out.println("Scaling decision: " + decision);
        }

        void report() {
            System.out.println("\nNAMESPACE: " + namespace);

            deploymentService.all().forEach(
                Deployment::report
            );

            System.out.println("Services: " + services.keySet());
            System.out.println("Storage: " + storage.keySet());
            System.out.println("Ingress: " + ingress.rules());
        }

        void failureRecovery(String deploymentName) {
            Deployment deployment =
                deploymentService.get(deploymentName);

            List<Pod> pods = deployment.getPods();

            if (pods.isEmpty()) {
                throw new KubernetesException(
                    "Deployment has no pods."
                );
            }

            deployment.failPod(pods.get(0).id());

            System.out.println(
                "Ready before recovery: " +
                deployment.readyReplicas()
            );

            ExecutorService executor =
                Executors.newSingleThreadExecutor();

            try {
                deploymentService
                    .reconcileAsync(deployment, executor)
                    .join();
            } finally {
                executor.shutdown();

                try {
                    if (!executor.awaitTermination(
                        5,
                        TimeUnit.SECONDS
                    )) {
                        executor.shutdownNow();
                    }
                } catch (InterruptedException exception) {
                    executor.shutdownNow();
                    Thread.currentThread().interrupt();
                    throw new KubernetesException(
                        "Reconciliation interrupted."
                    );
                }
            }

            System.out.println(
                "Ready after recovery: " +
                deployment.readyReplicas()
            );
        }

        Optional<IngressRule> resolve(
            String hostname,
            String path
        ) {
            return ingress.resolve(hostname, path);
        }

        Map<String, String> inspectSecret(String name) {
            return secrets.masked(name);
        }
    }

    private static void requireName(String name, String type) {
        if (
            name == null ||
            !name.matches("[a-z0-9]([-a-z0-9]*[a-z0-9])?") ||
            name.length() > 63
        ) {
            throw new KubernetesException(
                "Invalid " + type + " name."
            );
        }
    }

    private static void validatePort(int port) {
        if (port < 1 || port > 65535) {
            throw new KubernetesException("Invalid network port.");
        }
    }

    public static void main(String[] args) {
        try {
            KubernetesPlatform platform =
                new KubernetesPlatform("production");

            ResourceRequirements applicationResources =
                new ResourceRequirements(
                    250, 256, 500, 512
                );

            ResourceRequirements databaseResources =
                new ResourceRequirements(
                    500, 1024, 1000, 2048
                );

            platform.deploy(
                new Deployment(
                    "frontend",
                    new ContainerSpec(
                        "frontend",
                        "nginx:1.27",
                        80,
                        applicationResources
                    ),
                    2
                )
            );

            platform.deploy(
                new Deployment(
                    "api",
                    new ContainerSpec(
                        "api",
                        "node:22-alpine",
                        3000,
                        applicationResources
                    ),
                    3
                )
            );

            platform.deploy(
                new Deployment(
                    "database",
                    new ContainerSpec(
                        "database",
                        "postgres:17",
                        5432,
                        databaseResources
                    ),
                    1
                )
            );

            platform.deploy(
                new Deployment(
                    "cache",
                    new ContainerSpec(
                        "cache",
                        "redis:7.4",
                        6379,
                        applicationResources
                    ),
                    1
                )
            );

            platform.addService(
                new Service(
                    "frontend-service",
                    "frontend",
                    80,
                    80,
                    ServiceType.CLUSTER_IP
                )
            );

            platform.addService(
                new Service(
                    "api-service",
                    "api",
                    80,
                    3000,
                    ServiceType.CLUSTER_IP
                )
            );

            platform.addService(
                new Service(
                    "database-service",
                    "database",
                    5432,
                    5432,
                    ServiceType.CLUSTER_IP
                )
            );

            platform.addService(
                new Service(
                    "cache-service",
                    "cache",
                    6379,
                    6379,
                    ServiceType.CLUSTER_IP
                )
            );

            platform.addStorage(
                new PersistentVolumeClaim(
                    "postgres-data",
                    20,
                    AccessMode.READ_WRITE_ONCE,
                    "standard"
                )
            );

            SecureRandom random = new SecureRandom();

            byte[] password = new byte[32];
            random.nextBytes(password);

            String databasePassword =
                java.util.HexFormat.of().formatHex(password);

            platform.addSecret(
                "database-credentials",
                Map.of(
                    "username", "application_user",
                    "password", databasePassword
                )
            );

            platform.addIngress(
                new IngressRule(
                    "app.example.com",
                    "/",
                    "frontend-service",
                    80
                )
            );

            platform.addIngress(
                new IngressRule(
                    "app.example.com",
                    "/api",
                    "api-service",
                    80
                )
            );

            platform.report();

            System.out.println("\nHORIZONTAL SCALING");

            HorizontalPodAutoscaler hpa =
                new HorizontalPodAutoscaler(
                    "api",
                    2,
                    10,
                    70
                );

            platform.scale(hpa, 140);

            System.out.println("\nFAILURE RECOVERY");
            platform.failureRecovery("api");

            System.out.println("\nINGRESS ROUTING");

            System.out.println(
                platform.resolve(
                    "app.example.com",
                    "/api/users"
                )
            );

            System.out.println("\nSECRET INSPECTION");

            System.out.println(
                platform.inspectSecret(
                    "database-credentials"
                )
            );

            System.out.println("\nFINAL PLATFORM STATE");
            platform.report();

        } catch (KubernetesException exception) {
            System.err.println(
                "Platform operation failed: " +
                exception.getMessage()
            );

            System.exit(1);
        }
    }
}
