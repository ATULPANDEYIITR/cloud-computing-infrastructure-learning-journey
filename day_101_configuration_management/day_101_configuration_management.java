import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.TreeMap;
import java.util.function.Consumer;

/*
 * Enterprise Infrastructure Configuration Management.
 *
 * Java 17 implementation covering:
 * - Desired and actual configuration state
 * - Immutable resource definitions
 * - Dependency resolution
 * - Policy-based configuration validation
 * - Approval-controlled deployments
 * - Idempotency
 * - Drift detection
 * - Audit events
 * - Transactional in-memory recovery
 *
 * Compile:
 * javac ConfigurationManagement.java
 *
 * Run:
 * java ConfigurationManagement
 */

public class ConfigurationManagement {

    enum ResourceType {
        PACKAGE,
        SERVICE,
        FILE,
        SETTING
    }

    enum ResourceStatus {
        APPLIED,
        UNCHANGED,
        REJECTED,
        ROLLED_BACK
    }

    enum DeploymentStatus {
        CREATED,
        APPROVED,
        APPLYING,
        SUCCEEDED,
        FAILED
    }

    static class ConfigurationException extends RuntimeException {
        ConfigurationException(String message) {
            super(message);
        }
    }

    static class PolicyViolationException extends ConfigurationException {
        PolicyViolationException(String message) {
            super(message);
        }
    }

    static class DependencyException extends ConfigurationException {
        DependencyException(String message) {
            super(message);
        }
    }

    static class IdempotencyException extends ConfigurationException {
        IdempotencyException(String message) {
            super(message);
        }
    }

    record Resource(
        String id,
        ResourceType type,
        String name,
        Map<String, String> desired,
        List<String> dependencies
    ) {
        Resource {
            Objects.requireNonNull(id);
            Objects.requireNonNull(type);
            Objects.requireNonNull(name);
            Objects.requireNonNull(desired);
            Objects.requireNonNull(dependencies);

            desired = Map.copyOf(desired);
            dependencies = List.copyOf(dependencies);

            validate();
        }

        private void validate() {
            if (!id.matches("[a-zA-Z0-9_.-]{1,100}")) {
                throw new PolicyViolationException("Invalid resource ID.");
            }

            if (name.isBlank() || name.length() > 200) {
                throw new PolicyViolationException("Invalid resource name.");
            }

            if (new HashSet<>(dependencies).size() != dependencies.size()) {
                throw new PolicyViolationException(
                    "Duplicate dependencies are prohibited."
                );
            }

            if (dependencies.contains(id)) {
                throw new DependencyException(
                    "Resource cannot depend on itself."
                );
            }

            switch (type) {
                case PACKAGE -> {
                    String version = desired.get("version");

                    if (version == null || version.isBlank()) {
                        throw new PolicyViolationException(
                            "Package version is required."
                        );
                    }
                }

                case SERVICE -> {
                    if (!Set.of("running", "stopped")
                        .contains(desired.get("state"))) {
                        throw new PolicyViolationException(
                            "Invalid service state."
                        );
                    }

                    if (!Set.of("true", "false")
                        .contains(desired.get("enabled"))) {
                        throw new PolicyViolationException(
                            "Invalid service enabled setting."
                        );
                    }
                }

                case FILE -> {
                    if (!desired.containsKey("content")) {
                        throw new PolicyViolationException(
                            "File content is required."
                        );
                    }

                    String mode = desired.getOrDefault("mode", "0644");

                    if (!mode.matches("0[0-7]{3}")) {
                        throw new PolicyViolationException(
                            "Invalid file permission."
                        );
                    }

                    if (name.startsWith("/") ||
                        List.of(name.split("[/\\\\]")).contains("..")) {
                        throw new PolicyViolationException(
                            "Unsafe file path."
                        );
                    }
                }

                case SETTING -> {
                    if (!desired.containsKey("value")) {
                        throw new PolicyViolationException(
                            "Setting value is required."
                        );
                    }
                }
            }
        }
    }

    record ActualResource(
        String id,
        ResourceType type,
        String name,
        Map<String, String> configuration
    ) {
        ActualResource {
            configuration = Map.copyOf(configuration);
        }

        static ActualResource from(Resource resource) {
            return new ActualResource(
                resource.id(),
                resource.type(),
                resource.name(),
                resource.desired()
            );
        }
    }

    record AuditEvent(
        long revision,
        String resourceId,
        ResourceStatus status,
        String actor,
        Instant timestamp,
        String description
    ) {}

    record ChangeRequest(
        String operationId,
        String requester,
        boolean approved,
        List<Resource> resources
    ) {
        ChangeRequest {
            if (operationId == null ||
                operationId.isBlank() ||
                operationId.length() > 200) {
                throw new PolicyViolationException(
                    "Invalid operation ID."
                );
            }

            if (requester == null || requester.isBlank()) {
                throw new PolicyViolationException(
                    "Requester is required."
                );
            }

            resources = List.copyOf(resources);
        }
    }

    record DeploymentResult(
        String operationId,
        DeploymentStatus status,
        List<ResourceStatus> resourceStatuses,
        long revision
    ) {
        DeploymentResult {
            resourceStatuses = List.copyOf(resourceStatuses);
        }
    }

    record Policy(
        boolean requireApproval,
        boolean requirePinnedVersions,
        boolean allowServiceShutdown,
        boolean allowDirectChanges,
        int maximumResources
    ) {
        Policy {
            if (maximumResources < 1) {
                throw new IllegalArgumentException(
                    "Maximum resources must be positive."
                );
            }
        }

        static Policy production() {
            return new Policy(
                true,
                true,
                false,
                false,
                1000
            );
        }
    }

    interface ConfigurationAdapter {
        ActualResource read(String resourceId);

        void write(ActualResource resource);

        void restore(String resourceId, ActualResource previous);
    }

    static final class MemoryConfigurationAdapter
        implements ConfigurationAdapter {

        private final Map<String, ActualResource> resources =
            new HashMap<>();

        private boolean failNextWrite;

        @Override
        public synchronized ActualResource read(String resourceId) {
            return resources.get(resourceId);
        }

        @Override
        public synchronized void write(ActualResource resource) {
            if (failNextWrite) {
                failNextWrite = false;
                throw new ConfigurationException(
                    "Simulated infrastructure adapter failure."
                );
            }

            resources.put(resource.id(), resource);
        }

        @Override
        public synchronized void restore(
            String resourceId,
            ActualResource previous
        ) {
            if (previous == null) {
                resources.remove(resourceId);
            } else {
                resources.put(resourceId, previous);
            }
        }

        synchronized void simulateFailure() {
            failNextWrite = true;
        }

        synchronized Map<String, ActualResource> snapshot() {
            return new HashMap<>(resources);
        }
    }

    static final class PolicyEvaluator {
        private final Policy policy;

        PolicyEvaluator(Policy policy) {
            this.policy = policy;
        }

        void validate(ChangeRequest request) {
            if (request.resources().size() > policy.maximumResources()) {
                throw new PolicyViolationException(
                    "Deployment resource limit exceeded."
                );
            }

            if (policy.requireApproval() && !request.approved()) {
                throw new PolicyViolationException(
                    "Deployment requires approval."
                );
            }

            if (!policy.allowDirectChanges() &&
                request.resources().isEmpty()) {
                throw new PolicyViolationException(
                    "Empty configuration deployment is not allowed."
                );
            }

            for (Resource resource : request.resources()) {
                if (resource.type() == ResourceType.PACKAGE &&
                    policy.requirePinnedVersions() &&
                    !resource.desired()
                        .get("version")
                        .matches("\\d+\\.\\d+\\.\\d+")) {
                    throw new PolicyViolationException(
                        "Package version must be pinned: " +
                        resource.name()
                    );
                }

                if (resource.type() == ResourceType.SERVICE &&
                    !policy.allowServiceShutdown() &&
                    resource.desired().get("state").equals("stopped")) {
                    throw new PolicyViolationException(
                        "Production policy prohibits service shutdown."
                    );
                }
            }
        }
    }

    static final class DependencyResolver {

        List<Resource> resolve(List<Resource> resources) {
            Map<String, Resource> indexed = new TreeMap<>();

            for (Resource resource : resources) {
                if (indexed.putIfAbsent(resource.id(), resource) != null) {
                    throw new DependencyException(
                        "Duplicate resource: " + resource.id()
                    );
                }
            }

            Set<String> visited = new HashSet<>();
            Set<String> active = new HashSet<>();
            List<Resource> result = new ArrayList<>();

            for (String id : indexed.keySet()) {
                visit(id, indexed, visited, active, result);
            }

            return List.copyOf(result);
        }

        private void visit(
            String id,
            Map<String, Resource> indexed,
            Set<String> visited,
            Set<String> active,
            List<Resource> result
        ) {
            if (active.contains(id)) {
                throw new DependencyException(
                    "Dependency cycle detected: " + id
                );
            }

            if (visited.contains(id)) {
                return;
            }

            Resource resource = indexed.get(id);

            if (resource == null) {
                throw new DependencyException(
                    "Missing dependency: " + id
                );
            }

            active.add(id);

            resource.dependencies().stream()
                .sorted()
                .forEach(dependency -> {
                    if (!indexed.containsKey(dependency)) {
                        throw new DependencyException(
                            "Unknown dependency: " + dependency
                        );
                    }

                    visit(
                        dependency,
                        indexed,
                        visited,
                        active,
                        result
                    );
                });

            active.remove(id);
            visited.add(id);
            result.add(resource);
        }
    }

    static final class ConfigurationService {

        private final ConfigurationAdapter adapter;
        private final PolicyEvaluator policyEvaluator;
        private final DependencyResolver dependencyResolver;

        private final Map<String, String> completedOperations =
            new HashMap<>();

        private final List<AuditEvent> auditEvents =
            new ArrayList<>();

        private final Map<String, Consumer<AuditEvent>> listeners =
            new HashMap<>();

        private long revision;

        ConfigurationService(
            ConfigurationAdapter adapter,
            Policy policy
        ) {
            this.adapter = adapter;
            this.policyEvaluator = new PolicyEvaluator(policy);
            this.dependencyResolver = new DependencyResolver();
        }

        private String fingerprint(List<Resource> resources) {
            StringBuilder canonical = new StringBuilder();

            for (Resource resource : resources) {
                canonical.append(resource.id())
                    .append('|')
                    .append(resource.type())
                    .append('|')
                    .append(resource.name())
                    .append('|');

                new TreeMap<>(resource.desired()).forEach(
                    (key, value) -> canonical
                        .append(key)
                        .append('=')
                        .append(value)
                        .append(';')
                );

                resource.dependencies().stream()
                    .sorted()
                    .forEach(dependency ->
                        canonical.append("dep:")
                            .append(dependency)
                            .append(';')
                    );

                canonical.append('\n');
            }

            try {
                MessageDigest digest =
                    MessageDigest.getInstance("SHA-256");

                return HexFormat.of().formatHex(
                    digest.digest(
                        canonical.toString()
                            .getBytes(StandardCharsets.UTF_8)
                    )
                );

            } catch (NoSuchAlgorithmException exception) {
                throw new ConfigurationException(
                    "SHA-256 is unavailable."
                );
            }
        }

        void subscribe(
            String eventName,
            Consumer<AuditEvent> listener
        ) {
            listeners.put(eventName, listener);
        }

        private void publish(AuditEvent event) {
            Consumer<AuditEvent> listener =
                listeners.get("resource.changed");

            if (listener != null) {
                listener.accept(event);
            }
        }

        private ResourceStatus reconcile(
            Resource resource,
            String actor
        ) {
            ActualResource current = adapter.read(resource.id());
            ActualResource desired = ActualResource.from(resource);

            if (Objects.equals(current, desired)) {
                return ResourceStatus.UNCHANGED;
            }

            adapter.write(desired);

            AuditEvent event = new AuditEvent(
                ++revision,
                resource.id(),
                ResourceStatus.APPLIED,
                actor,
                Instant.now(),
                "Actual configuration reconciled."
            );

            auditEvents.add(event);
            publish(event);

            return ResourceStatus.APPLIED;
        }

        synchronized DeploymentResult apply(
            ChangeRequest request
        ) {
            policyEvaluator.validate(request);

            List<Resource> ordered =
                dependencyResolver.resolve(request.resources());

            String requestFingerprint = fingerprint(ordered);

            String existing =
                completedOperations.get(request.operationId());

            if (existing != null) {
                if (!existing.equals(requestFingerprint)) {
                    throw new IdempotencyException(
                        "Idempotency key reused with different input."
                    );
                }

                return new DeploymentResult(
                    request.operationId(),
                    DeploymentStatus.SUCCEEDED,
                    ordered.stream()
                        .map(r -> ResourceStatus.UNCHANGED)
                        .toList(),
                    revision
                );
            }

            /*
             * Capture every pre-deployment state before mutation.
             * This is transaction-like recovery, not a substitute
             * for distributed infrastructure transactions.
             */
            Map<String, ActualResource> snapshots =
                new LinkedHashMap<>();

            for (Resource resource : ordered) {
                snapshots.put(
                    resource.id(),
                    adapter.read(resource.id())
                );
            }

            int previousAuditSize = auditEvents.size();
            long previousRevision = revision;

            List<ResourceStatus> statuses = new ArrayList<>();

            try {
                for (Resource resource : ordered) {
                    for (String dependency : resource.dependencies()) {
                        if (adapter.read(dependency) == null) {
                            throw new DependencyException(
                                "Dependency not configured: " + dependency
                            );
                        }
                    }

                    statuses.add(
                        reconcile(resource, request.requester())
                    );
                }

                completedOperations.put(
                    request.operationId(),
                    requestFingerprint
                );

                return new DeploymentResult(
                    request.operationId(),
                    DeploymentStatus.SUCCEEDED,
                    statuses,
                    revision
                );

            } catch (RuntimeException exception) {
                List<String> ids =
                    new ArrayList<>(snapshots.keySet());

                for (int index = ids.size() - 1; index >= 0; index--) {
                    String id = ids.get(index);

                    adapter.restore(id, snapshots.get(id));
                }

                while (auditEvents.size() > previousAuditSize) {
                    auditEvents.remove(auditEvents.size() - 1);
                }

                revision = previousRevision;

                throw new ConfigurationException(
                    "Deployment failed and was restored: " +
                    exception.getMessage()
                );
            }
        }

        List<String> detectDrift(List<Resource> desiredResources) {
            List<String> drift = new ArrayList<>();

            for (Resource resource : desiredResources) {
                ActualResource actual = adapter.read(resource.id());
                ActualResource desired = ActualResource.from(resource);

                if (!Objects.equals(actual, desired)) {
                    drift.add(resource.id());
                }
            }

            return drift;
        }

        List<AuditEvent> getAuditEvents() {
            return List.copyOf(auditEvents);
        }

        long getRevision() {
            return revision;
        }
    }

    private static List<Resource> createInfrastructure() {
        return List.of(
            new Resource(
                "nginx_package",
                ResourceType.PACKAGE,
                "nginx",
                Map.of("version", "1.26.2"),
                List.of()
            ),

            new Resource(
                "nginx_config",
                ResourceType.FILE,
                "nginx.conf",
                Map.of(
                    "content", "worker_processes auto;",
                    "mode", "0644"
                ),
                List.of("nginx_package")
            ),

            new Resource(
                "nginx_service",
                ResourceType.SERVICE,
                "nginx",
                Map.of(
                    "state", "running",
                    "enabled", "true"
                ),
                List.of(
                    "nginx_package",
                    "nginx_config"
                )
            ),

            new Resource(
                "application_port",
                ResourceType.SETTING,
                "application.port",
                Map.of("value", "8080"),
                List.of()
            )
        );
    }

    private static void runTests() {
        MemoryConfigurationAdapter adapter =
            new MemoryConfigurationAdapter();

        ConfigurationService service =
            new ConfigurationService(
                adapter,
                Policy.production()
            );

        List<Resource> infrastructure = createInfrastructure();

        service.subscribe(
            "resource.changed",
            event -> System.out.println(
                "AUDIT EVENT: " + event.resourceId() +
                " revision=" + event.revision()
            )
        );

        ChangeRequest firstRequest = new ChangeRequest(
            "deployment-001",
            "release-engineer",
            true,
            infrastructure
        );

        DeploymentResult first = service.apply(firstRequest);

        if (first.resourceStatuses().size() != 4) {
            throw new AssertionError("Unexpected resource count.");
        }

        if (service.getRevision() != 4) {
            throw new AssertionError("Unexpected revision.");
        }

        DeploymentResult repeated = service.apply(firstRequest);

        if (repeated.resourceStatuses().stream()
            .anyMatch(status -> status != ResourceStatus.UNCHANGED)) {
            throw new AssertionError("Idempotency test failed.");
        }

        if (!service.detectDrift(infrastructure).isEmpty()) {
            throw new AssertionError("Unexpected drift.");
        }

        // Simulate a manual change outside the configuration manager.
        adapter.write(
            new ActualResource(
                "nginx_service",
                ResourceType.SERVICE,
                "nginx",
                Map.of(
                    "state", "stopped",
                    "enabled", "true"
                )
            )
        );

        if (service.detectDrift(infrastructure).size() != 1) {
            throw new AssertionError("Drift detection failed.");
        }

        service.apply(
            new ChangeRequest(
                "deployment-002",
                "release-engineer",
                true,
                infrastructure
            )
        );

        if (!service.detectDrift(infrastructure).isEmpty()) {
            throw new AssertionError("Drift reconciliation failed.");
        }

        try {
            service.apply(
                new ChangeRequest(
                    "deployment-003",
                    "release-engineer",
                    false,
                    infrastructure
                )
            );

            throw new AssertionError("Approval policy was bypassed.");

        } catch (PolicyViolationException expected) {
            System.out.println("Approval policy correctly enforced.");
        }

        long previousRevision = service.getRevision();

        adapter.simulateFailure();

        try {
            service.apply(
                new ChangeRequest(
                    "deployment-004",
                    "release-engineer",
                    true,
                    infrastructure
                )
            );

            throw new AssertionError("Failure was not detected.");

        } catch (ConfigurationException expected) {
            if (service.getRevision() != previousRevision) {
                throw new AssertionError(
                    "Failed deployment changed revision."
                );
            }
        }

        System.out.println("All Java 17 tests passed.");
        System.out.println("Final revision: " + service.getRevision());
        System.out.println(
            "Audit records: " + service.getAuditEvents().size()
        );
    }

    public static void main(String[] args) {
        try {
            runTests();
        } catch (Exception exception) {
            System.err.println(
                "Configuration management failure: " +
                exception.getMessage()
            );

            System.exit(1);
        }
    }
}
