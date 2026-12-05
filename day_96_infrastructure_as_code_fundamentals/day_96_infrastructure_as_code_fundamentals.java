import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.TreeMap;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.stream.Collectors;

/**
 * Infrastructure as Code Fundamentals
 *
 * Enterprise-oriented infrastructure governance system.
 *
 * Demonstrates:
 * - Declarative infrastructure specifications
 * - Imperative provisioning services
 * - Immutable resource models
 * - Environment-specific policies
 * - Desired and actual state reconciliation
 * - Dependency validation
 * - Approval-controlled changes
 * - Infrastructure drift detection
 * - Versioned configuration
 * - Audit records
 * - Failure recovery
 *
 * Java 17, no third-party dependencies.
 */

public class InfrastructureAsCode {

    // ========================================================
    // 1. DOMAIN ENUMS
    // ========================================================

    enum ResourceType {
        NETWORK,
        SERVER,
        DATABASE,
        STORAGE
    }

    enum Operation {
        CREATE,
        UPDATE,
        DELETE,
        NO_CHANGE
    }

    enum Environment {
        DEVELOPMENT,
        STAGING,
        PRODUCTION
    }

    enum ExecutionStatus {
        PLANNED,
        APPROVED,
        APPLYING,
        APPLIED,
        FAILED
    }


    // ========================================================
    // 2. EXCEPTIONS
    // ========================================================

    static class InfrastructureException extends RuntimeException {
        InfrastructureException(String message) {
            super(message);
        }
    }

    static class ValidationException extends InfrastructureException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class AuthorizationException extends InfrastructureException {
        AuthorizationException(String message) {
            super(message);
        }
    }

    static class ProviderException extends InfrastructureException {
        ProviderException(String message) {
            super(message);
        }
    }


    // ========================================================
    // 3. IMMUTABLE RESOURCE MODEL
    // ========================================================

    record Resource(
        String id,
        ResourceType type,
        Map<String, String> properties
    ) {

        Resource {
            Objects.requireNonNull(id);
            Objects.requireNonNull(type);
            Objects.requireNonNull(properties);

            properties = Map.copyOf(properties);

            if (!id.matches("[a-z][a-z0-9_-]{2,39}")) {
                throw new ValidationException(
                    "Invalid resource identifier: " + id
                );
            }
        }

        String property(String name) {
            return properties.get(name);
        }

        int integerProperty(String name) {

            try {
                return Integer.parseInt(properties.get(name));
            } catch (RuntimeException exception) {
                throw new ValidationException(
                    "Invalid integer property: " + name
                );
            }
        }
    }


    // ========================================================
    // 4. DECLARATIVE CONFIGURATION
    // ========================================================

    record InfrastructureConfiguration(
        String version,
        Environment environment,
        List<Resource> resources
    ) {

        InfrastructureConfiguration {
            Objects.requireNonNull(version);
            Objects.requireNonNull(environment);

            resources = List.copyOf(resources);

            if (!version.matches("\\d+\\.\\d+\\.\\d+")) {
                throw new ValidationException(
                    "Invalid configuration version."
                );
            }

            validateResources(resources);
        }

        private static void validateResources(
            List<Resource> resources
        ) {

            Set<String> identifiers = new HashSet<>();

            for (Resource resource : resources) {

                if (!identifiers.add(resource.id())) {
                    throw new ValidationException(
                        "Duplicate resource: " + resource.id()
                    );
                }

                if (resource.type() == ResourceType.SERVER) {

                    int cpu = resource.integerProperty("cpu");
                    int memory = resource.integerProperty("memory_gb");

                    if (cpu < 1 || cpu > 128) {
                        throw new ValidationException(
                            "Invalid server CPU."
                        );
                    }

                    if (memory < 1 || memory > 2048) {
                        throw new ValidationException(
                            "Invalid server memory."
                        );
                    }

                    if (resource.property("network_id") == null) {
                        throw new ValidationException(
                            "Server network dependency missing."
                        );
                    }
                }

                if (
                    resource.type() == ResourceType.DATABASE ||
                    resource.type() == ResourceType.STORAGE
                ) {

                    if ("true".equals(resource.property("public_access"))) {
                        throw new ValidationException(
                            "Public access is prohibited."
                        );
                    }
                }

                if (resource.type() == ResourceType.STORAGE) {

                    if (!"true".equals(resource.property("encryption"))) {
                        throw new ValidationException(
                            "Storage encryption is required."
                        );
                    }
                }
            }

            // Validate resource dependencies.
            Map<String, Resource> index = resources.stream()
                .collect(Collectors.toMap(
                    Resource::id,
                    resource -> resource
                ));

            for (Resource resource : resources) {

                if (resource.type() != ResourceType.SERVER) {
                    continue;
                }

                Resource network = index.get(
                    resource.property("network_id")
                );

                if (
                    network == null ||
                    network.type() != ResourceType.NETWORK
                ) {
                    throw new ValidationException(
                        "Invalid server network dependency."
                    );
                }
            }
        }
    }


    // ========================================================
    // 5. CHANGE AND AUDIT MODELS
    // ========================================================

    record Change(
        String resourceId,
        Operation operation,
        Resource before,
        Resource after
    ) {}

    record AuditRecord(
        String runId,
        String configurationVersion,
        String timestamp,
        ExecutionStatus status,
        int changeCount,
        String message
    ) {}


    // ========================================================
    // 6. POLICY INTERFACE
    // ========================================================

    interface GovernanceRule {

        String name();

        boolean evaluate(Resource resource);
    }


    static class EncryptionRule implements GovernanceRule {

        @Override
        public String name() {
            return "STORAGE_ENCRYPTION";
        }

        @Override
        public boolean evaluate(Resource resource) {

            return resource.type() != ResourceType.STORAGE ||
                "true".equals(resource.property("encryption"));
        }
    }


    static class PrivateDatabaseRule implements GovernanceRule {

        @Override
        public String name() {
            return "DATABASE_PRIVATE_ACCESS";
        }

        @Override
        public boolean evaluate(Resource resource) {

            return resource.type() != ResourceType.DATABASE ||
                !"true".equals(resource.property("public_access"));
        }
    }


    static class GovernancePolicy {

        private final List<GovernanceRule> rules;

        private final int requiredApprovals;

        private final boolean deletionApprovalRequired;

        GovernancePolicy(
            List<GovernanceRule> rules,
            int requiredApprovals,
            boolean deletionApprovalRequired
        ) {

            this.rules = List.copyOf(rules);

            if (requiredApprovals < 0) {
                throw new ValidationException(
                    "Approval count cannot be negative."
                );
            }

            this.requiredApprovals = requiredApprovals;
            this.deletionApprovalRequired = deletionApprovalRequired;
        }

        List<String> violations(
            InfrastructureConfiguration configuration
        ) {

            List<String> failures = new ArrayList<>();

            for (Resource resource : configuration.resources()) {

                for (GovernanceRule rule : rules) {

                    if (!rule.evaluate(resource)) {
                        failures.add(
                            resource.id() + ":" + rule.name()
                        );
                    }
                }
            }

            return failures;
        }
    }


    // ========================================================
    // 7. REVIEW AND APPROVAL MODEL
    // ========================================================

    record Approval(
        String reviewer,
        String team,
        Instant timestamp,
        boolean active
    ) {}

    static class ApprovalService {

        private final Set<String> authorizedReviewers;

        ApprovalService(Set<String> authorizedReviewers) {
            this.authorizedReviewers = Set.copyOf(
                authorizedReviewers
            );
        }

        int countValidApprovals(List<Approval> approvals) {

            Set<String> uniqueReviewers = new HashSet<>();

            for (Approval approval : approvals) {

                if (!approval.active()) {
                    continue;
                }

                if (!authorizedReviewers.contains(approval.reviewer())) {
                    continue;
                }

                uniqueReviewers.add(approval.reviewer());
            }

            return uniqueReviewers.size();
        }

        void validate(
            List<Approval> approvals,
            GovernancePolicy policy,
            boolean containsDeletion
        ) {

            int count = countValidApprovals(approvals);

            if (count < policy.requiredApprovals) {
                throw new AuthorizationException(
                    "Insufficient independent approvals."
                );
            }

            if (
                containsDeletion &&
                policy.deletionApprovalRequired &&
                count == 0
            ) {
                throw new AuthorizationException(
                    "Deletion approval is required."
                );
            }
        }
    }


    // ========================================================
    // 8. INFRASTRUCTURE PROVIDER
    // ========================================================

    static class InfrastructureProvider {

        private Map<String, Resource> resources =
            new LinkedHashMap<>();

        private final AtomicBoolean failNext =
            new AtomicBoolean(false);

        Map<String, Resource> snapshot() {
            return new LinkedHashMap<>(resources);
        }

        void injectFailure() {
            failNext.set(true);
        }

        void execute(Change change) {

            if (failNext.compareAndSet(true, false)) {
                throw new ProviderException(
                    "Simulated provider failure."
                );
            }

            switch (change.operation()) {

                case CREATE -> {

                    if (resources.containsKey(change.resourceId())) {
                        throw new ProviderException(
                            "Resource already exists."
                        );
                    }

                    resources.put(
                        change.resourceId(),
                        change.after()
                    );
                }

                case UPDATE -> {

                    if (!resources.containsKey(change.resourceId())) {
                        throw new ProviderException(
                            "Cannot update missing resource."
                        );
                    }

                    resources.put(
                        change.resourceId(),
                        change.after()
                    );
                }

                case DELETE -> {

                    if (resources.remove(change.resourceId()) == null) {
                        throw new ProviderException(
                            "Cannot delete missing resource."
                        );
                    }
                }

                case NO_CHANGE -> {
                    // No provider operation is required.
                }
            }
        }

        void restore(Map<String, Resource> snapshot) {
            resources = new LinkedHashMap<>(snapshot);
        }

        void simulateDrift(
            String resourceId,
            Resource replacement
        ) {

            if (!resources.containsKey(resourceId)) {
                throw new ProviderException(
                    "Resource does not exist."
                );
            }

            resources.put(resourceId, replacement);
        }

        void display() {

            new TreeMap<>(resources).forEach(
                (id, resource) -> System.out.println(
                    id + " " + resource.type() +
                    " " + resource.properties()
                )
            );
        }
    }


    // ========================================================
    // 9. PLANNING SERVICE
    // ========================================================

    static class PlanningService {

        List<Change> createPlan(
            InfrastructureConfiguration configuration,
            InfrastructureProvider provider
        ) {

            Map<String, Resource> desired = configuration.resources()
                .stream()
                .collect(Collectors.toMap(
                    Resource::id,
                    resource -> resource,
                    (first, second) -> first,
                    TreeMap::new
                ));

            Map<String, Resource> actual = provider.snapshot();

            List<Change> changes = new ArrayList<>();

            for (Map.Entry<String, Resource> entry : desired.entrySet()) {

                String id = entry.getKey();
                Resource wanted = entry.getValue();
                Resource current = actual.get(id);

                if (current == null) {

                    changes.add(new Change(
                        id,
                        Operation.CREATE,
                        null,
                        wanted
                    ));

                } else if (!current.equals(wanted)) {

                    changes.add(new Change(
                        id,
                        Operation.UPDATE,
                        current,
                        wanted
                    ));

                } else {

                    changes.add(new Change(
                        id,
                        Operation.NO_CHANGE,
                        current,
                        wanted
                    ));
                }
            }

            for (Map.Entry<String, Resource> entry : actual.entrySet()) {

                if (!desired.containsKey(entry.getKey())) {

                    changes.add(new Change(
                        entry.getKey(),
                        Operation.DELETE,
                        entry.getValue(),
                        null
                    ));
                }
            }

            return changes;
        }
    }


    // ========================================================
    // 10. ENTERPRISE EXECUTION SERVICE
    // ========================================================

    static class InfrastructureService {

        private final InfrastructureProvider provider;

        private final GovernancePolicy policy;

        private final ApprovalService approvalService;

        private final List<AuditRecord> auditRecords =
            new ArrayList<>();

        private ExecutionStatus status = ExecutionStatus.PLANNED;

        InfrastructureService(
            InfrastructureProvider provider,
            GovernancePolicy policy,
            ApprovalService approvalService
        ) {

            this.provider = provider;
            this.policy = policy;
            this.approvalService = approvalService;
        }

        void apply(
            InfrastructureConfiguration configuration,
            List<Change> changes,
            List<Approval> approvals
        ) {

            String runId = UUID.randomUUID().toString();

            Map<String, Resource> originalState =
                provider.snapshot();

            status = ExecutionStatus.APPROVED;

            try {

                List<String> violations =
                    policy.violations(configuration);

                if (!violations.isEmpty()) {
                    throw new AuthorizationException(
                        "Policy violations: " + violations
                    );
                }

                boolean hasDeletion = changes.stream()
                    .anyMatch(
                        change -> change.operation() == Operation.DELETE
                    );

                approvalService.validate(
                    approvals,
                    policy,
                    hasDeletion
                );

                status = ExecutionStatus.APPLYING;

                List<Change> ordered = changes.stream()
                    .sorted(
                        Comparator.comparingInt(
                            change -> switch (change.operation()) {
                                case CREATE -> 0;
                                case UPDATE -> 1;
                                case NO_CHANGE -> 2;
                                case DELETE -> 3;
                            }
                        )
                    )
                    .toList();

                for (Change change : ordered) {
                    provider.execute(change);
                }

                status = ExecutionStatus.APPLIED;

                record(
                    runId,
                    configuration,
                    changes.size(),
                    "Infrastructure reconciled successfully."
                );

            } catch (RuntimeException exception) {

                provider.restore(originalState);

                status = ExecutionStatus.FAILED;

                record(
                    runId,
                    configuration,
                    changes.size(),
                    exception.getMessage()
                );

                throw exception;
            }
        }

        private void record(
            String runId,
            InfrastructureConfiguration configuration,
            int count,
            String message
        ) {

            auditRecords.add(
                new AuditRecord(
                    runId,
                    configuration.version(),
                    Instant.now().toString(),
                    status,
                    count,
                    message
                )
            );
        }

        List<AuditRecord> auditRecords() {
            return List.copyOf(auditRecords);
        }

        ExecutionStatus status() {
            return status;
        }
    }


    // ========================================================
    // 11. SAMPLE CONFIGURATION
    // ========================================================

    static InfrastructureConfiguration sampleConfiguration() {

        List<Resource> resources = List.of(

            new Resource(
                "main-network",
                ResourceType.NETWORK,
                Map.of(
                    "cidr", "10.0.0.0/16",
                    "region", "ap-south-1"
                )
            ),

            new Resource(
                "application-server",
                ResourceType.SERVER,
                Map.of(
                    "cpu", "4",
                    "memory_gb", "16",
                    "network_id", "main-network"
                )
            ),

            new Resource(
                "application-database",
                ResourceType.DATABASE,
                Map.of(
                    "engine", "postgresql",
                    "version", "18",
                    "public_access", "false"
                )
            ),

            new Resource(
                "application-storage",
                ResourceType.STORAGE,
                Map.of(
                    "capacity_gb", "500",
                    "encryption", "true",
                    "public_access", "false"
                )
            )
        );

        return new InfrastructureConfiguration(
            "1.0.0",
            Environment.DEVELOPMENT,
            resources
        );
    }


    // ========================================================
    // 12. REPORTING
    // ========================================================

    static void displayPlan(List<Change> changes) {

        System.out.println("\nINFRASTRUCTURE PLAN");

        Map<Operation, Long> statistics = changes.stream()
            .collect(Collectors.groupingBy(
                Change::operation,
                Collectors.counting()
            ));

        changes.forEach(change ->
            System.out.println(
                change.operation() + " " + change.resourceId()
            )
        );

        System.out.println("Statistics: " + statistics);
    }


    // ========================================================
    // 13. MAIN APPLICATION
    // ========================================================

    public static void main(String[] args) {

        try {

            System.out.println("INFRASTRUCTURE AS CODE");
            System.out.println("==============================");

            InfrastructureConfiguration configuration =
                sampleConfiguration();

            InfrastructureProvider provider =
                new InfrastructureProvider();

            GovernancePolicy policy = new GovernancePolicy(
                List.of(
                    new EncryptionRule(),
                    new PrivateDatabaseRule()
                ),
                1,
                true
            );

            ApprovalService approvalService =
                new ApprovalService(
                    Set.of("security-reviewer", "platform-reviewer")
                );

            InfrastructureService service =
                new InfrastructureService(
                    provider,
                    policy,
                    approvalService
                );

            PlanningService planner = new PlanningService();

            List<Approval> approvals = List.of(
                new Approval(
                    "security-reviewer",
                    "security",
                    Instant.now(),
                    true
                )
            );

            List<Change> initialPlan = planner.createPlan(
                configuration,
                provider
            );

            displayPlan(initialPlan);

            service.apply(
                configuration,
                initialPlan,
                approvals
            );

            System.out.println("\nINITIAL PROVISIONING");
            provider.display();

            System.out.println("\nIDEMPOTENCY");

            List<Change> stablePlan = planner.createPlan(
                configuration,
                provider
            );

            displayPlan(stablePlan);

            // Introduce an external modification.
            Resource originalServer = configuration.resources()
                .stream()
                .filter(
                    resource -> resource.id().equals("application-server")
                )
                .findFirst()
                .orElseThrow();

            Resource driftedServer = new Resource(
                originalServer.id(),
                originalServer.type(),
                Map.of(
                    "cpu", "8",
                    "memory_gb", "16",
                    "network_id", "main-network"
                )
            );

            provider.simulateDrift(
                "application-server",
                driftedServer
            );

            System.out.println("\nDRIFT RECONCILIATION");

            List<Change> driftPlan = planner.createPlan(
                configuration,
                provider
            );

            displayPlan(driftPlan);

            service.apply(
                configuration,
                driftPlan,
                approvals
            );

            System.out.println("\nRECONCILED STATE");
            provider.display();

            // Simulate a provider error.
            System.out.println("\nFAILURE RECOVERY");

            provider.injectFailure();

            try {

                service.apply(
                    configuration,
                    driftPlan,
                    approvals
                );

            } catch (ProviderException exception) {

                System.out.println(
                    "Execution failure: " + exception.getMessage()
                );
            }

            System.out.println(
                "Execution status: " + service.status()
            );

            System.out.println("\nAUDIT RECORDS");

            service.auditRecords().forEach(System.out::println);

            System.out.println("\nFINAL RESOURCE COUNT: " +
                provider.snapshot().size());

        } catch (InfrastructureException exception) {

            System.err.println(
                "INFRASTRUCTURE ERROR: " + exception.getMessage()
            );

            System.exitCode = 1;
        }
    }
}
