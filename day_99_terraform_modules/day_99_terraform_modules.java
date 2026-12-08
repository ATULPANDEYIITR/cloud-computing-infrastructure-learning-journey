import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.function.Predicate;
import java.util.regex.Pattern;

/**
 * Enterprise Terraform Module Governance.
 *
 * Java 17, standard library only.
 *
 * Models module contracts, typed inputs, outputs, semantic versions,
 * dependencies, policy validation, planning and deployment transitions.
 */
public class TerraformModuleEnterprise {

    enum InputType {
        STRING,
        NUMBER,
        BOOLEAN,
        LIST,
        MAP
    }

    enum DeploymentState {
        CREATED,
        VALIDATED,
        PLANNED,
        APPLYING,
        APPLIED,
        FAILED
    }

    static class ModuleException extends RuntimeException {
        ModuleException(String message) {
            super(message);
        }
    }

    static class ValidationException extends ModuleException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class StateTransitionException extends ModuleException {
        StateTransitionException(String message) {
            super(message);
        }
    }

    record SemanticVersion(int major, int minor, int patch)
            implements Comparable<SemanticVersion> {

        SemanticVersion {
            if (major < 0 || minor < 0 || patch < 0) {
                throw new ValidationException(
                    "Version components cannot be negative."
                );
            }
        }

        static SemanticVersion parse(String value) {
            if (value == null ||
                !value.matches("\\d+\\.\\d+\\.\\d+")) {
                throw new ValidationException(
                    "Invalid semantic version: " + value
                );
            }

            String[] parts = value.split("\\.");

            return new SemanticVersion(
                Integer.parseInt(parts[0]),
                Integer.parseInt(parts[1]),
                Integer.parseInt(parts[2])
            );
        }

        @Override
        public int compareTo(SemanticVersion other) {
            int result = Integer.compare(major, other.major);

            if (result != 0) return result;

            result = Integer.compare(minor, other.minor);

            if (result != 0) return result;

            return Integer.compare(patch, other.patch);
        }

        @Override
        public String toString() {
            return major + "." + minor + "." + patch;
        }
    }

    record InputDefinition(
        String name,
        InputType type,
        boolean required,
        Object defaultValue,
        boolean sensitive,
        Set<Object> allowedValues,
        Double minimum,
        Double maximum
    ) {
        InputDefinition {
            Objects.requireNonNull(name);
            Objects.requireNonNull(type);

            if (!name.matches("[a-z][a-z0-9_]*")) {
                throw new ValidationException(
                    "Invalid input name: " + name
                );
            }

            allowedValues = Collections.unmodifiableSet(
                new HashSet<>(allowedValues)
            );
        }

        void validate(Object value) {
            if (value == null) {
                if (required && defaultValue == null) {
                    throw new ValidationException(
                        "Missing input: " + name
                    );
                }
                return;
            }

            boolean valid = switch (type) {
                case STRING -> value instanceof String;
                case NUMBER -> value instanceof Number;
                case BOOLEAN -> value instanceof Boolean;
                case LIST -> value instanceof List<?>;
                case MAP -> value instanceof Map<?, ?>;
            };

            if (!valid) {
                throw new ValidationException(
                    "Incorrect type for input: " + name
                );
            }

            if (type == InputType.NUMBER) {
                double number = ((Number) value).doubleValue();

                if (!Double.isFinite(number)) {
                    throw new ValidationException(
                        "Non-finite number: " + name
                    );
                }

                if (minimum != null && number < minimum) {
                    throw new ValidationException(
                        name + " is below its minimum."
                    );
                }

                if (maximum != null && number > maximum) {
                    throw new ValidationException(
                        name + " exceeds its maximum."
                    );
                }
            }

            if (
                !allowedValues.isEmpty() &&
                !allowedValues.contains(value)
            ) {
                throw new ValidationException(
                    "Unsupported value for: " + name
                );
            }
        }
    }

    record OutputDefinition(
        String name,
        String description,
        boolean sensitive,
        boolean required
    ) {
        OutputDefinition {
            Objects.requireNonNull(name);
            Objects.requireNonNull(description);
        }
    }

    record ModuleReference(
        String name,
        SemanticVersion version,
        String source
    ) {
        ModuleReference {
            Objects.requireNonNull(name);
            Objects.requireNonNull(version);
            Objects.requireNonNull(source);

            if (!name.matches("[a-z][a-z0-9_-]*")) {
                throw new ValidationException(
                    "Invalid module name."
                );
            }

            if (source.isBlank()) {
                throw new ValidationException(
                    "Module source cannot be empty."
                );
            }
        }
    }

    record ModuleDefinition(
        ModuleReference reference,
        String description,
        Map<String, InputDefinition> inputs,
        Map<String, OutputDefinition> outputs,
        Set<String> dependencies,
        List<String> resources
    ) {
        ModuleDefinition {
            Objects.requireNonNull(reference);

            inputs = Collections.unmodifiableMap(
                new LinkedHashMap<>(inputs)
            );

            outputs = Collections.unmodifiableMap(
                new LinkedHashMap<>(outputs)
            );

            dependencies = Collections.unmodifiableSet(
                new HashSet<>(dependencies)
            );

            resources = List.copyOf(resources);

            inputs.forEach((name, definition) -> {
                if (!name.equals(definition.name())) {
                    throw new ValidationException(
                        "Input definition key mismatch."
                    );
                }
            });

            outputs.forEach((name, definition) -> {
                if (!name.equals(definition.name())) {
                    throw new ValidationException(
                        "Output definition key mismatch."
                    );
                }
            });
        }

        Map<String, Object> resolveInputs(
            Map<String, Object> supplied
        ) {
            for (String name : supplied.keySet()) {
                if (!inputs.containsKey(name)) {
                    throw new ValidationException(
                        "Unknown module input: " + name
                    );
                }
            }

            Map<String, Object> resolved = new LinkedHashMap<>();

            for (var entry : inputs.entrySet()) {
                String name = entry.getKey();
                InputDefinition definition = entry.getValue();

                Object value = supplied.containsKey(name)
                    ? supplied.get(name)
                    : definition.defaultValue();

                definition.validate(value);

                if (value != null) {
                    resolved.put(name, value);
                }
            }

            return Collections.unmodifiableMap(resolved);
        }

        Map<String, Object> redact(
            Map<String, Object> values
        ) {
            Map<String, Object> result = new LinkedHashMap<>();

            values.forEach((name, value) -> {
                InputDefinition definition = inputs.get(name);

                result.put(
                    name,
                    definition.sensitive()
                        ? "[REDACTED]"
                        : value
                );
            });

            return result;
        }
    }

    interface ModulePolicy {
        void evaluate(ModuleDefinition module);
    }

    static class ProductionModulePolicy implements ModulePolicy {

        @Override
        public void evaluate(ModuleDefinition module) {
            if (module.reference().version().major() < 1) {
                throw new ValidationException(
                    "Production modules require major version 1 or higher."
                );
            }

            if (module.resources().isEmpty()) {
                throw new ValidationException(
                    "A deployable module must declare resources."
                );
            }

            for (InputDefinition input : module.inputs().values()) {
                if (
                    input.name().toLowerCase().contains("password") &&
                    !input.sensitive()
                ) {
                    throw new ValidationException(
                        "Credential inputs must be sensitive."
                    );
                }
            }
        }
    }

    static class ModuleRegistry {
        private final Map<String, ModuleDefinition> modules =
            new HashMap<>();

        void register(ModuleDefinition module) {
            String name = module.reference().name();

            ModuleDefinition existing = modules.get(name);

            if (existing != null) {
                int comparison = module.reference().version().compareTo(
                    existing.reference().version()
                );

                if (comparison <= 0) {
                    throw new ValidationException(
                        "Module versions must increase: " + name
                    );
                }
            }

            modules.put(name, module);
        }

        ModuleDefinition get(String name) {
            ModuleDefinition module = modules.get(name);

            if (module == null) {
                throw new ValidationException(
                    "Unknown module: " + name
                );
            }

            return module;
        }

        List<String> dependencyOrder(String root) {
            List<String> result = new ArrayList<>();
            Set<String> visited = new HashSet<>();
            Set<String> active = new HashSet<>();

            visit(root, visited, active, result);

            return List.copyOf(result);
        }

        private void visit(
            String name,
            Set<String> visited,
            Set<String> active,
            List<String> result
        ) {
            if (active.contains(name)) {
                throw new ValidationException(
                    "Circular module dependency: " + name
                );
            }

            if (visited.contains(name)) return;

            ModuleDefinition module = get(name);

            active.add(name);

            module.dependencies().stream()
                .sorted()
                .forEach(dependency ->
                    visit(dependency, visited, active, result)
                );

            active.remove(name);
            visited.add(name);
            result.add(name);
        }
    }

    static class Deployment {
        private final String id;
        private final ModuleDefinition module;
        private final Map<String, Object> inputs;
        private Map<String, Object> outputs = Map.of();
        private DeploymentState state = DeploymentState.CREATED;
        private String failure;

        Deployment(
            String id,
            ModuleDefinition module,
            Map<String, Object> inputs
        ) {
            this.id = id;
            this.module = module;
            this.inputs = inputs;
        }

        void transition(DeploymentState expected,
                        DeploymentState next) {
            if (state != expected) {
                throw new StateTransitionException(
                    "Cannot transition from " + state +
                    "; expected " + expected
                );
            }

            state = next;
        }

        void fail(String reason) {
            state = DeploymentState.FAILED;
            failure = reason;
        }
    }

    static class ModuleGovernanceService {
        private final ModuleRegistry registry;
        private final ModulePolicy policy;

        private final Map<String, Deployment> deployments =
            new HashMap<>();

        ModuleGovernanceService(
            ModuleRegistry registry,
            ModulePolicy policy
        ) {
            this.registry = registry;
            this.policy = policy;
        }

        Deployment create(
            String id,
            String moduleName,
            Map<String, Object> supplied
        ) {
            if (
                id == null ||
                !id.matches("[A-Za-z0-9_-]{1,64}")
            ) {
                throw new ValidationException(
                    "Invalid deployment identifier."
                );
            }

            if (deployments.containsKey(id)) {
                throw new ValidationException(
                    "Deployment identifier already exists."
                );
            }

            ModuleDefinition module = registry.get(moduleName);

            policy.evaluate(module);

            Map<String, Object> resolved =
                module.resolveInputs(supplied);

            Deployment deployment = new Deployment(
                id,
                module,
                resolved
            );

            deployment.transition(
                DeploymentState.CREATED,
                DeploymentState.VALIDATED
            );

            deployments.put(id, deployment);

            return deployment;
        }

        List<String> plan(String id) {
            Deployment deployment = get(id);

            deployment.transition(
                DeploymentState.VALIDATED,
                DeploymentState.PLANNED
            );

            return registry.dependencyOrder(
                deployment.module.reference().name()
            );
        }

        void applySimulation(String id) {
            Deployment deployment = get(id);

            deployment.transition(
                DeploymentState.PLANNED,
                DeploymentState.APPLYING
            );

            try {
                Map<String, Object> outputs = new LinkedHashMap<>();

                for (OutputDefinition output :
                     deployment.module.outputs().values()) {

                    if (!output.sensitive()) {
                        outputs.put(
                            output.name(),
                            "simulated:" + id + ":" + output.name()
                        );
                    }
                }

                deployment.outputs = Collections.unmodifiableMap(
                    outputs
                );

                deployment.transition(
                    DeploymentState.APPLYING,
                    DeploymentState.APPLIED
                );

            } catch (RuntimeException exception) {
                deployment.fail(exception.getMessage());
                throw exception;
            }
        }

        Map<String, Object> report(String id) {
            Deployment deployment = get(id);

            Map<String, Object> result = new LinkedHashMap<>();

            result.put("deployment_id", deployment.id);
            result.put(
                "module",
                deployment.module.reference().name()
            );
            result.put(
                "version",
                deployment.module.reference().version().toString()
            );
            result.put("state", deployment.state.name());
            result.put(
                "inputs",
                deployment.module.redact(deployment.inputs)
            );
            result.put(
                "output_names",
                List.copyOf(deployment.outputs.keySet())
            );
            result.put("failure", deployment.failure);

            return Collections.unmodifiableMap(result);
        }

        private Deployment get(String id) {
            Deployment deployment = deployments.get(id);

            if (deployment == null) {
                throw new ValidationException(
                    "Deployment not found: " + id
                );
            }

            return deployment;
        }
    }

    static InputDefinition stringInput(
        String name,
        boolean sensitive
    ) {
        return new InputDefinition(
            name,
            InputType.STRING,
            true,
            null,
            sensitive,
            Set.of(),
            null,
            null
        );
    }

    static ModuleDefinition networkModule() {
        Map<String, InputDefinition> inputs = Map.of(
            "cidr_block",
            stringInput("cidr_block", false),

            "environment",
            new InputDefinition(
                "environment",
                InputType.STRING,
                true,
                null,
                false,
                Set.of("development", "staging", "production"),
                null,
                null
            )
        );

        Map<String, OutputDefinition> outputs = Map.of(
            "network_id",
            new OutputDefinition(
                "network_id",
                "Virtual network identifier.",
                false,
                true
            )
        );

        return new ModuleDefinition(
            new ModuleReference(
                "network",
                SemanticVersion.parse("1.0.0"),
                "./modules/network"
            ),
            "Reusable network module.",
            inputs,
            outputs,
            Set.of(),
            List.of("aws_vpc.main", "aws_subnet.public")
        );
    }

    static ModuleDefinition databaseModule() {
        Map<String, InputDefinition> inputs = Map.of(
            "storage_gb",
            new InputDefinition(
                "storage_gb",
                InputType.NUMBER,
                false,
                20,
                false,
                Set.of(),
                20.0,
                1000.0
            ),

            "admin_password",
            stringInput("admin_password", true)
        );

        Map<String, OutputDefinition> outputs = Map.of(
            "database_endpoint",
            new OutputDefinition(
                "database_endpoint",
                "Database connection endpoint.",
                false,
                true
            ),

            "database_password",
            new OutputDefinition(
                "database_password",
                "Sensitive database credential.",
                true,
                false
            )
        );

        return new ModuleDefinition(
            new ModuleReference(
                "database",
                SemanticVersion.parse("1.0.0"),
                "./modules/database"
            ),
            "Reusable database module.",
            inputs,
            outputs,
            Set.of("network"),
            List.of(
                "aws_db_subnet_group.main",
                "aws_db_instance.main"
            )
        );
    }

    public static void main(String[] args) {
        try {
            ModuleRegistry registry = new ModuleRegistry();

            registry.register(networkModule());
            registry.register(databaseModule());

            ModuleGovernanceService service =
                new ModuleGovernanceService(
                    registry,
                    new ProductionModulePolicy()
                );

            Deployment deployment = service.create(
                "deployment-001",
                "database",
                Map.of(
                    "storage_gb", 100,
                    "admin_password", "Example-Secret-123!"
                )
            );

            List<String> executionOrder = service.plan(
                deployment.id
            );

            System.out.println("Dependency execution order:");

            executionOrder.forEach(
                name -> System.out.println("  " + name)
            );

            service.applySimulation(deployment.id);

            System.out.println("\nDeployment report:");

            service.report(deployment.id).forEach(
                (key, value) ->
                    System.out.println(key + ": " + value)
            );

            System.out.println("\nTesting invalid input:");

            try {
                service.create(
                    "deployment-invalid",
                    "database",
                    Map.of(
                        "storage_gb", 10,
                        "admin_password", "secret"
                    )
                );
            } catch (ValidationException exception) {
                System.out.println(
                    "Rejected: " + exception.getMessage()
                );
            }

        } catch (ModuleException exception) {
            System.err.println(
                "Deployment error: " + exception.getMessage()
            );
            System.exit(1);
        }
    }
}
