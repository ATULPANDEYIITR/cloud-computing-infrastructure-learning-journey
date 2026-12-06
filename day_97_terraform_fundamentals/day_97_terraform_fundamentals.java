import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.EnumMap;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;
import java.util.Set;
import java.util.UUID;
import java.util.function.Predicate;
import java.util.stream.Collectors;

/**
 * Terraform Fundamentals: Enterprise Infrastructure Governance.
 *
 * Java 17
 * No external dependencies.
 */
public class TerraformEnterprise {

    enum WorkflowState {
        NEW,
        INITIALIZED,
        VALIDATED,
        PLANNED,
        APPLIED,
        DESTROYED,
        FAILED
    }

    enum ResourceAction {
        CREATE,
        UPDATE,
        DELETE,
        NO_OP
    }

    enum VariableType {
        STRING,
        NUMBER,
        BOOLEAN,
        LIST,
        MAP
    }

    enum ReviewState {
        PENDING,
        APPROVED,
        CHANGES_REQUESTED,
        DISMISSED
    }

    record Provider(
        String name,
        String version,
        String region
    ) {
        Provider {
            requireText(name, "Provider name");
            requireText(version, "Provider version");
            requireText(region, "Provider region");

            if (!version.matches("\\d+\\.\\d+\\.\\d+")) {
                throw new IllegalArgumentException(
                    "Provider version must be semantic"
                );
            }
        }
    }

    record Variable(
        String name,
        VariableType type,
        Object value,
        boolean sensitive
    ) {
        Variable {
            requireIdentifier(name, "Variable name");
            Objects.requireNonNull(type, "Variable type");
            Objects.requireNonNull(value, "Variable value");

            validateType(type, value);
        }

        String safeValue() {
            return sensitive ? "[REDACTED]" : value.toString();
        }
    }

    record Resource(
        String address,
        String provider,
        Map<String, Object> attributes
    ) {
        Resource {
            requireText(address, "Resource address");
            requireText(provider, "Resource provider");

            Objects.requireNonNull(attributes);

            if (attributes.isEmpty()) {
                throw new IllegalArgumentException(
                    "Resource attributes cannot be empty"
                );
            }

            attributes = Collections.unmodifiableMap(
                new LinkedHashMap<>(attributes)
            );
        }
    }

    record Output(
        String name,
        Predicate<Map<String, Resource>> condition,
        java.util.function.Function<
            Map<String, Resource>, Object
        > resolver,
        boolean sensitive
    ) {
        Output {
            requireIdentifier(name, "Output name");
            Objects.requireNonNull(condition);
            Objects.requireNonNull(resolver);
        }

        String evaluate(Map<String, Resource> state) {
            if (!condition.test(state)) {
                throw new IllegalStateException(
                    "Output cannot be evaluated: " + name
                );
            }

            return sensitive
                ? "[REDACTED]"
                : String.valueOf(resolver.apply(state));
        }
    }

    record PlanAction(
        String address,
        ResourceAction action
    ) {}

    record Plan(
        String id,
        Instant createdAt,
        List<PlanAction> actions
    ) {
        Plan {
            actions = List.copyOf(actions);
        }

        long count(ResourceAction action) {
            return actions.stream()
                .filter(item -> item.action() == action)
                .count();
        }
    }

    record Review(
        String reviewer,
        ReviewState state,
        boolean eligibleReviewer,
        String commitId
    ) {
        Review {
            requireText(reviewer, "Reviewer");
            Objects.requireNonNull(state);
            requireText(commitId, "Commit ID");
        }
    }

    record BranchProtectionPolicy(
        boolean protectedBranch,
        boolean allowDirectPush,
        boolean allowForcePush,
        boolean allowDeletion,
        boolean requireLinearHistory,
        int requiredApprovals,
        Set<String> requiredChecks
    ) {
        BranchProtectionPolicy {
            if (requiredApprovals < 0) {
                throw new IllegalArgumentException(
                    "Required approvals cannot be negative"
                );
            }

            requiredChecks = Set.copyOf(requiredChecks);
        }
    }

    record MergeRequest(
        String id,
        String sourceBranch,
        String targetBranch,
        boolean draft,
        boolean conflicts,
        boolean conversationsResolved,
        boolean linearHistory,
        List<Review> reviews,
        Map<String, Boolean> checks,
        boolean sourceExists,
        boolean targetExists
    ) {
        MergeRequest {
            requireText(id, "Merge request ID");
            requireText(sourceBranch, "Source branch");
            requireText(targetBranch, "Target branch");

            if (sourceBranch.equals(targetBranch)) {
                throw new IllegalArgumentException(
                    "Source and target branches must differ"
                );
            }

            reviews = List.copyOf(reviews);
            checks = Map.copyOf(checks);
        }
    }

    record EligibilityResult(
        boolean eligible,
        List<String> errors
    ) {
        EligibilityResult {
            errors = List.copyOf(errors);
        }
    }

    static void requireText(String value, String label) {
        if (value == null || value.isBlank()) {
            throw new IllegalArgumentException(
                label + " cannot be empty"
            );
        }
    }

    static void requireIdentifier(String value, String label) {
        requireText(value, label);

        if (!value.matches("[A-Za-z_][A-Za-z0-9_]*")) {
            throw new IllegalArgumentException(
                "Invalid " + label
            );
        }
    }

    static void validateType(VariableType type, Object value) {
        boolean valid = switch (type) {
            case STRING -> value instanceof String;
            case NUMBER ->
                value instanceof Number
                && !(value instanceof Double d && !Double.isFinite(d))
                && !(value instanceof Float f && !Float.isFinite(f));
            case BOOLEAN -> value instanceof Boolean;
            case LIST -> value instanceof List<?>;
            case MAP -> value instanceof Map<?, ?>;
        };

        if (!valid) {
            throw new IllegalArgumentException(
                "Value does not match variable type " + type
            );
        }
    }

    static class ProviderRegistry {
        private final Map<String, Provider> providers =
            new LinkedHashMap<>();

        void register(Provider provider) {
            if (providers.putIfAbsent(
                provider.name(),
                provider
            ) != null) {
                throw new IllegalArgumentException(
                    "Provider already registered"
                );
            }
        }

        Provider get(String name) {
            Provider provider = providers.get(name);

            if (provider == null) {
                throw new IllegalArgumentException(
                    "Provider not configured: " + name
                );
            }

            return provider;
        }

        Set<String> names() {
            return Set.copyOf(providers.keySet());
        }
    }

    static class InfrastructureCatalog {
        private final ProviderRegistry providers;
        private final Map<String, Resource> resources =
            new LinkedHashMap<>();

        InfrastructureCatalog(ProviderRegistry providers) {
            this.providers = providers;
        }

        void register(Resource resource) {
            providers.get(resource.provider());

            if (resources.putIfAbsent(
                resource.address(),
                resource
            ) != null) {
                throw new IllegalArgumentException(
                    "Duplicate resource address"
                );
            }
        }

        Map<String, Resource> resources() {
            return Collections.unmodifiableMap(resources);
        }
    }

    static class PlanService {

        Plan createPlan(
            Map<String, Resource> current,
            Map<String, Resource> desired
        ) {
            List<PlanAction> actions = new ArrayList<>();

            desired.forEach((address, resource) -> {
                Resource existing = current.get(address);

                if (existing == null) {
                    actions.add(new PlanAction(
                        address,
                        ResourceAction.CREATE
                    ));
                } else if (
                    !existing.attributes().equals(
                        resource.attributes()
                    ) ||
                    !existing.provider().equals(resource.provider())
                ) {
                    actions.add(new PlanAction(
                        address,
                        ResourceAction.UPDATE
                    ));
                } else {
                    actions.add(new PlanAction(
                        address,
                        ResourceAction.NO_OP
                    ));
                }
            });

            current.keySet().stream()
                .filter(address -> !desired.containsKey(address))
                .forEach(address -> actions.add(
                    new PlanAction(address, ResourceAction.DELETE)
                ));

            return new Plan(
                UUID.randomUUID().toString(),
                Instant.now(),
                actions
            );
        }
    }

    static class WorkflowService {
        private WorkflowState state = WorkflowState.NEW;

        private Map<String, Resource> infrastructureState =
            new LinkedHashMap<>();

        private final InfrastructureCatalog catalog;
        private final PlanService planService;

        private Plan currentPlan;

        WorkflowService(
            InfrastructureCatalog catalog,
            PlanService planService
        ) {
            this.catalog = catalog;
            this.planService = planService;
        }

        private void transition(WorkflowState next) {
            Map<WorkflowState, Set<WorkflowState>> allowed =
                new EnumMap<>(WorkflowState.class);

            allowed.put(WorkflowState.NEW, Set.of(
                WorkflowState.INITIALIZED
            ));

            allowed.put(WorkflowState.INITIALIZED, Set.of(
                WorkflowState.VALIDATED
            ));

            allowed.put(WorkflowState.VALIDATED, Set.of(
                WorkflowState.PLANNED
            ));

            allowed.put(WorkflowState.PLANNED, Set.of(
                WorkflowState.APPLIED
            ));

            allowed.put(WorkflowState.APPLIED, Set.of(
                WorkflowState.DESTROYED
            ));

            allowed.put(WorkflowState.DESTROYED, Set.of());

            if (!allowed.get(state).contains(next)) {
                throw new IllegalStateException(
                    "Invalid transition: " + state + " -> " + next
                );
            }

            state = next;
        }

        void initialize() {
            transition(WorkflowState.INITIALIZED);
        }

        void validate() {
            if (state != WorkflowState.INITIALIZED) {
                throw new IllegalStateException(
                    "Initialization required"
                );
            }

            if (catalog.resources().isEmpty()) {
                throw new IllegalStateException(
                    "No infrastructure resources defined"
                );
            }

            catalog.resources().values().forEach(resource ->
                catalog.resources().get(resource.address())
            );

            transition(WorkflowState.VALIDATED);
        }

        Plan plan() {
            if (state != WorkflowState.VALIDATED) {
                throw new IllegalStateException(
                    "Configuration must be validated"
                );
            }

            currentPlan = planService.createPlan(
                infrastructureState,
                catalog.resources()
            );

            transition(WorkflowState.PLANNED);

            return currentPlan;
        }

        void apply() {
            if (state != WorkflowState.PLANNED) {
                throw new IllegalStateException(
                    "A valid plan is required"
                );
            }

            // Replace state only after the desired configuration
            // has passed validation and plan construction.
            Map<String, Resource> replacement =
                new LinkedHashMap<>(catalog.resources());

            infrastructureState = replacement;

            transition(WorkflowState.APPLIED);
        }

        void destroy() {
            if (state != WorkflowState.APPLIED) {
                throw new IllegalStateException(
                    "Infrastructure must be applied first"
                );
            }

            infrastructureState = new LinkedHashMap<>();
            transition(WorkflowState.DESTROYED);
        }

        WorkflowState state() {
            return state;
        }

        Map<String, Resource> stateSnapshot() {
            return Collections.unmodifiableMap(
                new LinkedHashMap<>(infrastructureState)
            );
        }
    }

    static class GovernanceService {
        private final BranchProtectionPolicy policy;

        GovernanceService(BranchProtectionPolicy policy) {
            this.policy = policy;
        }

        EligibilityResult evaluate(MergeRequest request) {
            List<String> errors = new ArrayList<>();

            if (!request.sourceExists()) {
                errors.add("Source branch does not exist");
            }

            if (!request.targetExists()) {
                errors.add("Target branch does not exist");
            }

            if (request.draft()) {
                errors.add("Draft requests cannot be merged");
            }

            if (request.conflicts()) {
                errors.add("Merge conflicts must be resolved");
            }

            if (!request.conversationsResolved()) {
                errors.add("Unresolved conversations exist");
            }

            if (policy.protectedBranch()) {
                long approvals = request.reviews().stream()
                    .filter(review ->
                        review.eligibleReviewer()
                        && review.state() == ReviewState.APPROVED
                    )
                    .map(Review::reviewer)
                    .distinct()
                    .count();

                boolean changesRequested =
                    request.reviews().stream()
                        .anyMatch(review ->
                            review.eligibleReviewer()
                            && review.state()
                                == ReviewState.CHANGES_REQUESTED
                        );

                if (changesRequested) {
                    errors.add(
                        "An eligible reviewer requested changes"
                    );
                }

                if (approvals < policy.requiredApprovals()) {
                    errors.add("Insufficient eligible approvals");
                }

                for (String check : policy.requiredChecks()) {
                    if (!Boolean.TRUE.equals(
                        request.checks().get(check)
                    )) {
                        errors.add(
                            "Required check missing or failed: " + check
                        );
                    }
                }

                if (
                    policy.requireLinearHistory()
                    && !request.linearHistory()
                ) {
                    errors.add("Linear history is required");
                }
            }

            return new EligibilityResult(
                errors.isEmpty(),
                errors
            );
        }

        void validateBranchOperation(
            boolean directPush,
            boolean forcePush,
            boolean delete
        ) {
            if (!policy.protectedBranch()) {
                return;
            }

            if (directPush && !policy.allowDirectPush()) {
                throw new SecurityException(
                    "Direct push is prohibited"
                );
            }

            if (forcePush && !policy.allowForcePush()) {
                throw new SecurityException(
                    "Force push is prohibited"
                );
            }

            if (delete && !policy.allowDeletion()) {
                throw new SecurityException(
                    "Branch deletion is prohibited"
                );
            }
        }
    }

    static void runTests() {
        ProviderRegistry providers = new ProviderRegistry();

        providers.register(new Provider(
            "aws",
            "5.82.0",
            "ap-south-1"
        ));

        InfrastructureCatalog catalog =
            new InfrastructureCatalog(providers);

        catalog.register(new Resource(
            "aws_instance.application",
            "aws",
            Map.of(
                "ami", "ami-0123456789abcdef0",
                "instance_type", "t3.micro"
            )
        ));

        catalog.register(new Resource(
            "aws_s3_bucket.application_data",
            "aws",
            Map.of(
                "bucket", "application-data-example",
                "versioning", true
            )
        ));

        Variable region = new Variable(
            "region",
            VariableType.STRING,
            "ap-south-1",
            false
        );

        Variable password = new Variable(
            "database_password",
            VariableType.STRING,
            "sample-secret",
            true
        );

        Variable instanceCount = new Variable(
            "instance_count",
            VariableType.NUMBER,
            2,
            false
        );

        System.out.println("Terraform Enterprise Configuration");
        System.out.println("Provider: " + providers.get("aws"));
        System.out.println("Region: " + region.safeValue());
        System.out.println("Instance count: " + instanceCount.safeValue());
        System.out.println("Password: " + password.safeValue());

        WorkflowService workflow = new WorkflowService(
            catalog,
            new PlanService()
        );

        workflow.initialize();
        workflow.validate();

        Plan plan = workflow.plan();

        System.out.println("\nInfrastructure plan");
        System.out.println("Plan ID: " + plan.id());

        for (PlanAction action : plan.actions()) {
            System.out.println(
                action.action() + " " + action.address()
            );
        }

        workflow.apply();

        if (workflow.stateSnapshot().size() != 2) {
            throw new AssertionError("Infrastructure state mismatch");
        }

        BranchProtectionPolicy policy =
            new BranchProtectionPolicy(
                true,
                false,
                false,
                false,
                true,
                2,
                Set.of("terraform_validate", "security_scan")
            );

        GovernanceService governance =
            new GovernanceService(policy);

        List<Review> reviews = List.of(
            new Review(
                "reviewer-a",
                ReviewState.APPROVED,
                true,
                "commit-001"
            ),
            new Review(
                "reviewer-b",
                ReviewState.APPROVED,
                true,
                "commit-001"
            )
        );

        MergeRequest request = new MergeRequest(
            "MR-101",
            "feature/infrastructure",
            "main",
            false,
            false,
            true,
            true,
            reviews,
            Map.of(
                "terraform_validate", true,
                "security_scan", true
            ),
            true,
            true
        );

        EligibilityResult result =
            governance.evaluate(request);

        System.out.println("\nGovernance result: "
            + (result.eligible() ? "ELIGIBLE" : "REJECTED"));

        result.errors().forEach(
            error -> System.out.println("ERROR: " + error)
        );

        if (!result.eligible()) {
            throw new AssertionError(
                "Valid merge request was rejected"
            );
        }

        MergeRequest failedRequest = new MergeRequest(
            "MR-102",
            "feature/infrastructure",
            "main",
            false,
            false,
            true,
            true,
            reviews,
            Map.of(
                "terraform_validate", true,
                "security_scan", false
            ),
            true,
            true
        );

        EligibilityResult failed =
            governance.evaluate(failedRequest);

        if (failed.eligible()) {
            throw new AssertionError(
                "Failed security check was accepted"
            );
        }

        System.out.println(
            "Failed-check rejection: " + failed.errors()
        );

        try {
            governance.validateBranchOperation(true, false, false);
            throw new AssertionError("Direct push was accepted");
        } catch (SecurityException expected) {
            System.out.println(
                "Direct push correctly rejected"
            );
        }

        workflow.destroy();

        System.out.println(
            "\nFinal workflow state: " + workflow.state()
        );

        System.out.println(
            "Remaining resources: "
            + workflow.stateSnapshot().size()
        );

        System.out.println("All Java 17 tests passed.");
    }

    public static void main(String[] args) {
        try {
            runTests();
        } catch (Exception exception) {
            System.err.println(
                "Execution failed: " + exception.getMessage()
            );

            System.exit(1);
        }
    }
}
