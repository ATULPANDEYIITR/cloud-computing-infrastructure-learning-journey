import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Deque;
import java.util.EnumSet;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.TreeSet;
import java.util.concurrent.atomic.AtomicLong;

/*
 * Advanced Terraform Enterprise Governance Model
 *
 * Java 17
 *
 * Covers:
 * - Typed infrastructure resources
 * - Dependency graph validation
 * - Isolated workspaces
 * - Lifecycle policies
 * - Provisioner execution
 * - Dynamic blocks
 * - Plan and apply services
 * - State revisions
 * - Destruction controls
 * - Enterprise audit events
 */

public class AdvancedTerraform {

    enum ResourceState {
        PLANNED,
        CREATING,
        CREATED,
        UPDATED,
        REPLACED,
        DESTROYED,
        FAILED
    }

    enum Action {
        CREATE,
        UPDATE,
        REPLACE,
        NO_OP,
        DESTROY
    }

    enum ProvisionerWhen {
        CREATE,
        DESTROY
    }

    static class TerraformException extends RuntimeException {
        TerraformException(String message) {
            super(message);
        }
    }

    static class ValidationException extends TerraformException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class DependencyException extends TerraformException {
        DependencyException(String message) {
            super(message);
        }
    }

    static class ProvisionerException extends TerraformException {
        ProvisionerException(String message) {
            super(message);
        }
    }

    record DynamicEntry(Map<String, Object> values) {
        DynamicEntry {
            Objects.requireNonNull(values, "Dynamic values required");
            values = Map.copyOf(values);
        }
    }

    record DynamicBlock(
        String name,
        Set<String> requiredFields,
        List<DynamicEntry> entries
    ) {
        DynamicBlock {
            if (name == null || name.isBlank()) {
                throw new ValidationException(
                    "Dynamic block name is required"
                );
            }

            requiredFields = Set.copyOf(requiredFields);
            entries = List.copyOf(entries);

            for (int i = 0; i < entries.size(); i++) {
                DynamicEntry entry = entries.get(i);

                for (String field : requiredFields) {
                    if (!entry.values().containsKey(field)) {
                        throw new ValidationException(
                            "Missing " + field + " in " + name +
                            " entry " + i
                        );
                    }
                }
            }
        }

        List<Map<String, Object>> expand() {
            return entries.stream()
                .map(DynamicEntry::values)
                .toList();
        }
    }

    record Provisioner(
        String name,
        ProvisionerWhen when,
        boolean simulatedFailure
    ) {
        Provisioner {
            if (name == null || name.isBlank()) {
                throw new ValidationException(
                    "Provisioner name is required"
                );
            }

            Objects.requireNonNull(when);
        }
    }

    record LifecyclePolicy(
        boolean createBeforeDestroy,
        boolean preventDestroy,
        Set<String> ignoreChanges,
        Set<String> replaceTriggeredBy
    ) {
        LifecyclePolicy {
            ignoreChanges = Set.copyOf(ignoreChanges);
            replaceTriggeredBy = Set.copyOf(replaceTriggeredBy);
        }

        static LifecyclePolicy standard() {
            return new LifecyclePolicy(
                false,
                false,
                Set.of(),
                Set.of()
            );
        }

        Action evaluate(
            Map<String, Object> current,
            Map<String, Object> desired
        ) {
            Set<String> keys = new HashSet<>(current.keySet());
            keys.addAll(desired.keySet());

            Set<String> effectiveChanges = new HashSet<>();

            for (String key : keys) {
                if (
                    !Objects.equals(current.get(key), desired.get(key)) &&
                    !ignoreChanges.contains(key)
                ) {
                    effectiveChanges.add(key);
                }
            }

            if (effectiveChanges.isEmpty()) {
                return Action.NO_OP;
            }

            return effectiveChanges.stream()
                .anyMatch(replaceTriggeredBy::contains)
                    ? Action.REPLACE
                    : Action.UPDATE;
        }
    }

    static final class Resource {
        private final String name;
        private final String type;
        private Map<String, Object> attributes;
        private final Set<String> dependencies;
        private final LifecyclePolicy lifecycle;
        private final List<Provisioner> provisioners;
        private final List<DynamicBlock> dynamicBlocks;

        private ResourceState state = ResourceState.PLANNED;
        private long version;

        Resource(
            String name,
            String type,
            Map<String, Object> attributes,
            Set<String> dependencies,
            LifecyclePolicy lifecycle,
            List<Provisioner> provisioners,
            List<DynamicBlock> dynamicBlocks
        ) {
            if (
                name == null ||
                !name.matches("[A-Za-z_][A-Za-z0-9_-]{0,63}")
            ) {
                throw new ValidationException(
                    "Invalid resource name"
                );
            }

            if (type == null || type.isBlank()) {
                throw new ValidationException(
                    "Resource type is required"
                );
            }

            this.name = name;
            this.type = type;
            this.attributes = Map.copyOf(attributes);
            this.dependencies = Set.copyOf(dependencies);
            this.lifecycle = Objects.requireNonNull(lifecycle);
            this.provisioners = List.copyOf(provisioners);
            this.dynamicBlocks = List.copyOf(dynamicBlocks);
        }

        String name() {
            return name;
        }

        ResourceState state() {
            return state;
        }

        Map<String, Object> attributes() {
            return attributes;
        }

        Set<String> dependencies() {
            return dependencies;
        }

        LifecyclePolicy lifecycle() {
            return lifecycle;
        }

        void setState(ResourceState state) {
            this.state = Objects.requireNonNull(state);
        }

        void updateAttributes(Map<String, Object> attributes) {
            this.attributes = Map.copyOf(attributes);
            version++;
        }

        long version() {
            return version;
        }

        List<Map<String, Object>> expandBlocks(String blockName) {
            return dynamicBlocks.stream()
                .filter(block -> block.name().equals(blockName))
                .findFirst()
                .orElseThrow(() ->
                    new ValidationException(
                        "Unknown dynamic block: " + blockName
                    )
                )
                .expand();
        }

        void executeProvisioners(
            ProvisionerWhen when
        ) {
            for (Provisioner provisioner : provisioners) {
                if (provisioner.when() != when) {
                    continue;
                }

                System.out.println(
                    "Provisioner executing: " + provisioner.name()
                );

                if (provisioner.simulatedFailure()) {
                    throw new ProvisionerException(
                        "Provisioner failed: " + provisioner.name()
                    );
                }
            }
        }
    }

    record PlanItem(
        String resourceName,
        Action action,
        String reason
    ) {}

    record AuditEvent(
        long sequence,
        String workspace,
        String event,
        String subject
    ) {}

    static final class Workspace {
        private final String name;
        private final Map<String, Resource> resources =
            new LinkedHashMap<>();

        private final Map<String, Object> outputs =
            new LinkedHashMap<>();

        private long revision;
        private boolean locked;

        Workspace(String name) {
            if (
                name == null ||
                !name.matches("[A-Za-z0-9_-]{1,64}")
            ) {
                throw new ValidationException(
                    "Invalid workspace name"
                );
            }

            this.name = name;
        }

        String name() {
            return name;
        }

        long revision() {
            return revision;
        }

        Map<String, Resource> resources() {
            return Collections.unmodifiableMap(resources);
        }

        Map<String, Object> outputs() {
            return Collections.unmodifiableMap(outputs);
        }

        void putOutput(String key, Object value) {
            if (key == null || key.isBlank()) {
                throw new ValidationException(
                    "Output name is required"
                );
            }

            outputs.put(key, value);
        }

        void addResource(Resource resource) {
            if (resources.containsKey(resource.name())) {
                throw new ValidationException(
                    "Duplicate resource: " + resource.name()
                );
            }

            resources.put(resource.name(), resource);

            try {
                topologicalOrder();
            } catch (RuntimeException error) {
                resources.remove(resource.name());
                throw error;
            }
        }

        List<String> topologicalOrder() {
            Map<String, Integer> indegree = new HashMap<>();
            Map<String, List<String>> dependents = new HashMap<>();

            for (String name : resources.keySet()) {
                indegree.put(name, 0);
                dependents.put(name, new ArrayList<>());
            }

            for (Resource resource : resources.values()) {
                for (String dependency : resource.dependencies()) {
                    if (!resources.containsKey(dependency)) {
                        throw new DependencyException(
                            resource.name() +
                            " depends on missing resource " + dependency
                        );
                    }

                    indegree.merge(resource.name(), 1, Integer::sum);
                    dependents.get(dependency).add(resource.name());
                }
            }

            Deque<String> queue = new ArrayDeque<>();

            indegree.entrySet().stream()
                .filter(entry -> entry.getValue() == 0)
                .map(Map.Entry::getKey)
                .sorted()
                .forEach(queue::addLast);

            List<String> result = new ArrayList<>();

            while (!queue.isEmpty()) {
                String current = queue.removeFirst();
                result.add(current);

                dependents.get(current).stream()
                    .sorted()
                    .forEach(child -> {
                        int remaining = indegree.merge(
                            child,
                            -1,
                            Integer::sum
                        );

                        if (remaining == 0) {
                            queue.addLast(child);
                        }
                    });
            }

            if (result.size() != resources.size()) {
                throw new DependencyException(
                    "Dependency cycle detected"
                );
            }

            return result;
        }

        List<PlanItem> plan() {
            List<PlanItem> plan = new ArrayList<>();

            for (String name : topologicalOrder()) {
                Resource resource = resources.get(name);

                boolean existing = EnumSet.of(
                    ResourceState.CREATED,
                    ResourceState.UPDATED,
                    ResourceState.REPLACED
                ).contains(resource.state());

                plan.add(new PlanItem(
                    name,
                    existing ? Action.NO_OP : Action.CREATE,
                    existing
                        ? "Resource exists in workspace state"
                        : "Resource requires creation"
                ));
            }

            return List.copyOf(plan);
        }

        void apply() {
            if (locked) {
                throw new TerraformException(
                    "Workspace already locked"
                );
            }

            locked = true;

            try {
                for (String name : topologicalOrder()) {
                    Resource resource = resources.get(name);

                    if (
                        resource.state() == ResourceState.CREATED ||
                        resource.state() == ResourceState.UPDATED ||
                        resource.state() == ResourceState.REPLACED
                    ) {
                        continue;
                    }

                    for (String dependency : resource.dependencies()) {
                        ResourceState dependencyState =
                            resources.get(dependency).state();

                        if (
                            dependencyState != ResourceState.CREATED &&
                            dependencyState != ResourceState.UPDATED &&
                            dependencyState != ResourceState.REPLACED
                        ) {
                            throw new DependencyException(
                                "Dependency not ready: " + dependency
                            );
                        }
                    }

                    try {
                        resource.setState(ResourceState.CREATING);
                        resource.executeProvisioners(
                            ProvisionerWhen.CREATE
                        );
                        resource.setState(ResourceState.CREATED);
                    } catch (RuntimeException error) {
                        resource.setState(ResourceState.FAILED);
                        throw error;
                    }
                }

                revision++;

            } finally {
                locked = false;
            }
        }
    }

    static final class AuditService {
        private final AtomicLong sequence = new AtomicLong();
        private final List<AuditEvent> events = new ArrayList<>();

        void record(String workspace, String event, String subject) {
            events.add(new AuditEvent(
                sequence.incrementAndGet(),
                workspace,
                event,
                subject
            ));
        }

        List<AuditEvent> events() {
            return List.copyOf(events);
        }
    }

    static final class TerraformGovernanceService {
        private final Map<String, Workspace> workspaces =
            new HashMap<>();

        private final AuditService audit = new AuditService();

        private Workspace activeWorkspace;

        void createWorkspace(String name) {
            if (workspaces.containsKey(name)) {
                throw new ValidationException(
                    "Workspace already exists"
                );
            }

            Workspace workspace = new Workspace(name);
            workspaces.put(name, workspace);

            audit.record(name, "WORKSPACE_CREATED", name);
        }

        void selectWorkspace(String name) {
            Workspace workspace = workspaces.get(name);

            if (workspace == null) {
                throw new ValidationException(
                    "Unknown workspace: " + name
                );
            }

            activeWorkspace = workspace;
        }

        Workspace current() {
            if (activeWorkspace == null) {
                throw new TerraformException(
                    "No active workspace"
                );
            }

            return activeWorkspace;
        }

        List<PlanItem> plan() {
            return current().plan();
        }

        void apply() {
            Workspace workspace = current();
            workspace.apply();

            audit.record(
                workspace.name(),
                "APPLY_COMPLETED",
                "revision-" + workspace.revision()
            );
        }

        Action updateResource(
            String resourceName,
            Map<String, Object> desired
        ) {
            Resource resource = current().resources.get(resourceName);

            if (resource == null) {
                throw new ValidationException(
                    "Unknown resource: " + resourceName
                );
            }

            Action action = resource.lifecycle().evaluate(
                resource.attributes(),
                desired
            );

            if (action == Action.NO_OP) {
                return action;
            }

            if (
                action == Action.REPLACE &&
                resource.lifecycle().preventDestroy()
            ) {
                throw new TerraformException(
                    "prevent_destroy blocks replacement"
                );
            }

            if (action == Action.REPLACE) {
                resource.setState(ResourceState.REPLACED);
            } else {
                resource.setState(ResourceState.UPDATED);
            }

            resource.updateAttributes(desired);

            audit.record(
                current().name(),
                action.name(),
                resourceName
            );

            return action;
        }

        void destroyResource(String resourceName) {
            Workspace workspace = current();
            Resource resource = workspace.resources.get(resourceName);

            if (resource == null) {
                throw new ValidationException(
                    "Unknown resource"
                );
            }

            if (resource.lifecycle().preventDestroy()) {
                throw new TerraformException(
                    "prevent_destroy blocks deletion"
                );
            }

            boolean hasActiveDependent = workspace.resources.values()
                .stream()
                .anyMatch(candidate ->
                    candidate.dependencies().contains(resourceName) &&
                    candidate.state() != ResourceState.DESTROYED
                );

            if (hasActiveDependent) {
                throw new DependencyException(
                    "Active resources depend on " + resourceName
                );
            }

            resource.executeProvisioners(ProvisionerWhen.DESTROY);
            resource.setState(ResourceState.DESTROYED);

            audit.record(
                workspace.name(),
                "RESOURCE_DESTROYED",
                resourceName
            );
        }

        List<AuditEvent> auditEvents() {
            return audit.events();
        }
    }

    private static Resource networkResource() {
        return new Resource(
            "network",
            "aws_vpc",
            Map.of("cidr_block", "10.0.0.0/16"),
            Set.of(),
            new LifecyclePolicy(
                false,
                true,
                Set.of(),
                Set.of()
            ),
            List.of(),
            List.of()
        );
    }

    private static Resource subnetResource() {
        return new Resource(
            "subnet",
            "aws_subnet",
            Map.of("cidr_block", "10.0.1.0/24"),
            Set.of("network"),
            new LifecyclePolicy(
                true,
                false,
                Set.of(),
                Set.of()
            ),
            List.of(),
            List.of()
        );
    }

    private static Resource applicationResource() {
        DynamicBlock ingress = new DynamicBlock(
            "ingress",
            Set.of("fromPort", "toPort", "protocol"),
            List.of(
                new DynamicEntry(Map.of(
                    "fromPort", 443,
                    "toPort", 443,
                    "protocol", "tcp"
                )),
                new DynamicEntry(Map.of(
                    "fromPort", 8080,
                    "toPort", 8080,
                    "protocol", "tcp"
                ))
            )
        );

        return new Resource(
            "application",
            "aws_instance",
            Map.of(
                "instance_type", "t3.small",
                "ami_id", "ami-initial",
                "monitoring", false
            ),
            Set.of("subnet"),
            new LifecyclePolicy(
                true,
                false,
                Set.of("monitoring"),
                Set.of("ami_id")
            ),
            List.of(
                new Provisioner(
                    "bootstrap",
                    ProvisionerWhen.CREATE,
                    false
                )
            ),
            List.of(ingress)
        );
    }

    public static void main(String[] args) {
        try {
            TerraformGovernanceService service =
                new TerraformGovernanceService();

            service.createWorkspace("development");
            service.createWorkspace("production");

            service.selectWorkspace("development");

            Workspace development = service.current();

            development.addResource(networkResource());
            development.addResource(subnetResource());
            development.addResource(applicationResource());

            development.putOutput(
                "environment",
                "development"
            );

            System.out.println("INITIAL PLAN");

            service.plan().forEach(System.out::println);

            System.out.println("\nAPPLY");
            service.apply();

            System.out.println(
                "Workspace revision: " + development.revision()
            );

            System.out.println("\nDYNAMIC BLOCK EXPANSION");

            System.out.println(
                development.resources()
                    .get("application")
                    .expandBlocks("ingress")
            );

            System.out.println("\nLIFECYCLE EVALUATION");

            Action action = service.updateResource(
                "application",
                Map.of(
                    "instance_type", "t3.medium",
                    "ami_id", "ami-updated",
                    "monitoring", true
                )
            );

            System.out.println("Update action: " + action);

            System.out.println("\nDESTRUCTION POLICY");

            try {
                service.destroyResource("network");
            } catch (TerraformException error) {
                System.out.println(
                    "Expected rejection: " + error.getMessage()
                );
            }

            System.out.println("\nWORKSPACE ISOLATION");

            service.selectWorkspace("production");

            System.out.println(
                "Production resources: " +
                service.current().resources().size()
            );

            System.out.println("\nAUDIT EVENTS");

            service.auditEvents().forEach(System.out::println);

            if (
                development.resources()
                    .get("application").state() != ResourceState.REPLACED
            ) {
                throw new AssertionError(
                    "Application replacement was not recorded"
                );
            }

            System.out.println("\nAll enterprise checks passed.");

        } catch (TerraformException error) {
            System.err.println(
                "Terraform error: " + error.getMessage()
            );
            System.exit(1);
        }
    }
}
