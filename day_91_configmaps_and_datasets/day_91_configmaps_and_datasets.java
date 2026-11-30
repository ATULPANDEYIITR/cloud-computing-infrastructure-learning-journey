import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.EnumSet;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.concurrent.atomic.AtomicLong;
import java.util.regex.Pattern;
import java.security.SecureRandom;

/**
 * ConfigMaps and Secrets: Enterprise Configuration Governance
 *
 * Java 17
 *
 * Demonstrates:
 * - Domain-driven configuration management
 * - ConfigMap and Secret resource modeling
 * - Namespace isolation
 * - Immutable configuration snapshots
 * - Configuration precedence
 * - Reviewer-independent access policies
 * - Secret rotation
 * - Runtime configuration reload
 * - Audit events
 * - Validation and failure handling
 */
public class ConfigManagement {

    enum ResourceType {
        CONFIG_MAP,
        SECRET
    }

    enum Permission {
        READ,
        WRITE,
        DELETE
    }

    enum ResourceState {
        ACTIVE,
        DELETED
    }

    static class ConfigurationException extends RuntimeException {
        ConfigurationException(String message) {
            super(message);
        }
    }

    static class AccessDeniedException extends ConfigurationException {
        AccessDeniedException(String message) {
            super(message);
        }
    }

    static class ValidationException extends ConfigurationException {
        ValidationException(String message) {
            super(message);
        }
    }

    record Identity(
        String name,
        Set<Permission> permissions
    ) {
        Identity {
            Objects.requireNonNull(name);
            permissions = Collections.unmodifiableSet(
                EnumSet.copyOf(
                    permissions.isEmpty()
                        ? EnumSet.noneOf(Permission.class)
                        : permissions
                )
            );
        }

        boolean hasPermission(Permission permission) {
            return permissions.contains(permission);
        }
    }

    record AuditEvent(
        Instant timestamp,
        String identity,
        String operation,
        String resource,
        String result
    ) {}

    interface AccessPolicy {
        void authorize(Identity identity, Permission permission);
    }

    static class RoleBasedAccessPolicy implements AccessPolicy {

        @Override
        public void authorize(
            Identity identity,
            Permission permission
        ) {
            if (!identity.hasPermission(permission)) {
                throw new AccessDeniedException(
                    identity.name() + " lacks " + permission
                );
            }
        }
    }

    static final class ConfigurationResource {

        private static final Pattern KEY_PATTERN =
            Pattern.compile("[A-Za-z_][A-Za-z0-9_]*");

        private final String name;
        private final String namespace;
        private final ResourceType type;
        private final Map<String, String> data;
        private final boolean immutable;
        private final long version;
        private final Map<String, String> labels;

        ConfigurationResource(
            String name,
            String namespace,
            ResourceType type,
            Map<String, String> data,
            boolean immutable,
            long version,
            Map<String, String> labels
        ) {
            if (
                name == null ||
                !name.matches("[a-z0-9]([-a-z0-9]*[a-z0-9])?")
            ) {
                throw new ValidationException("Invalid resource name.");
            }

            if (namespace == null || namespace.isBlank()) {
                throw new ValidationException("Namespace is required.");
            }

            this.name = name;
            this.namespace = namespace;
            this.type = Objects.requireNonNull(type);
            this.immutable = immutable;
            this.version = version;

            Map<String, String> validated = new HashMap<>();

            if (data == null || data.isEmpty()) {
                throw new ValidationException("Resource data is empty.");
            }

            data.forEach((key, value) -> {
                if (
                    key == null ||
                    !KEY_PATTERN.matcher(key).matches()
                ) {
                    throw new ValidationException(
                        "Invalid configuration key."
                    );
                }

                if (value == null) {
                    throw new ValidationException(
                        "Configuration value cannot be null."
                    );
                }

                validated.put(key, value);
            });

            this.data = Collections.unmodifiableMap(validated);

            this.labels = Collections.unmodifiableMap(
                new HashMap<>(labels)
            );
        }

        String name() {
            return name;
        }

        String namespace() {
            return namespace;
        }

        ResourceType type() {
            return type;
        }

        Map<String, String> data() {
            return data;
        }

        boolean immutable() {
            return immutable;
        }

        long version() {
            return version;
        }

        String key() {
            return namespace + "/" + name;
        }

        Map<String, Object> describe() {
            Map<String, Object> result = new HashMap<>();

            result.put("name", name);
            result.put("namespace", namespace);
            result.put("type", type);
            result.put("version", version);
            result.put("immutable", immutable);

            Map<String, String> safeData = new HashMap<>();

            data.keySet().forEach(key -> {
                safeData.put(
                    key,
                    type == ResourceType.SECRET
                        ? "***REDACTED***"
                        : data.get(key)
                );
            });

            result.put("data", safeData);

            return Collections.unmodifiableMap(result);
        }
    }

    static class ConfigurationRepository {

        private final Map<String, ConfigurationResource> resources =
            new HashMap<>();

        private final List<AuditEvent> auditEvents =
            new ArrayList<>();

        private final AccessPolicy accessPolicy;

        ConfigurationRepository(AccessPolicy accessPolicy) {
            this.accessPolicy = accessPolicy;
        }

        synchronized void create(
            ConfigurationResource resource,
            Identity identity
        ) {
            accessPolicy.authorize(identity, Permission.WRITE);

            if (resources.containsKey(resource.key())) {
                throw new ConfigurationException(
                    "Resource already exists."
                );
            }

            resources.put(resource.key(), resource);

            audit(identity, "CREATE", resource.key(), "SUCCESS");
        }

        synchronized ConfigurationResource read(
            String namespace,
            String name,
            ResourceType type,
            Identity identity
        ) {
            accessPolicy.authorize(identity, Permission.READ);

            String key = namespace + "/" + name;

            ConfigurationResource resource = resources.get(key);

            if (resource == null || resource.type() != type) {
                audit(identity, "READ", key, "NOT_FOUND");

                throw new ConfigurationException(
                    "Resource not found or type mismatch."
                );
            }

            audit(identity, "READ", key, "SUCCESS");

            return resource;
        }

        synchronized ConfigurationResource update(
            String namespace,
            String name,
            Map<String, String> data,
            Identity identity
        ) {
            accessPolicy.authorize(identity, Permission.WRITE);

            String key = namespace + "/" + name;

            ConfigurationResource current = resources.get(key);

            if (current == null) {
                throw new ConfigurationException(
                    "Resource does not exist."
                );
            }

            if (current.immutable()) {
                throw new ConfigurationException(
                    "Immutable resources cannot be modified."
                );
            }

            ConfigurationResource replacement =
                new ConfigurationResource(
                    current.name(),
                    current.namespace(),
                    current.type(),
                    data,
                    false,
                    current.version() + 1,
                    Map.of()
                );

            // Replace only after all resource validation succeeds.
            resources.put(key, replacement);

            audit(identity, "UPDATE", key, "SUCCESS");

            return replacement;
        }

        synchronized void delete(
            String namespace,
            String name,
            Identity identity
        ) {
            accessPolicy.authorize(identity, Permission.DELETE);

            String key = namespace + "/" + name;

            if (resources.remove(key) == null) {
                throw new ConfigurationException(
                    "Resource does not exist."
                );
            }

            audit(identity, "DELETE", key, "SUCCESS");
        }

        private void audit(
            Identity identity,
            String operation,
            String resource,
            String result
        ) {
            auditEvents.add(
                new AuditEvent(
                    Instant.now(),
                    identity.name(),
                    operation,
                    resource,
                    result
                )
            );
        }

        synchronized List<AuditEvent> auditTrail() {
            return List.copyOf(auditEvents);
        }
    }

    interface ConfigurationValidator {
        void validate(Map<String, String> configuration);
    }

    static class ProductionConfigurationValidator
        implements ConfigurationValidator {

        private final Set<String> requiredKeys;

        ProductionConfigurationValidator(Set<String> requiredKeys) {
            this.requiredKeys = Set.copyOf(requiredKeys);
        }

        @Override
        public void validate(Map<String, String> configuration) {
            for (String key : requiredKeys) {
                if (
                    !configuration.containsKey(key) ||
                    configuration.get(key).isBlank()
                ) {
                    throw new ValidationException(
                        "Missing required setting: " + key
                    );
                }
            }

            int port;

            try {
                port = Integer.parseInt(configuration.get("APP_PORT"));
            } catch (NumberFormatException exception) {
                throw new ValidationException(
                    "APP_PORT must be an integer."
                );
            }

            if (port < 1 || port > 65535) {
                throw new ValidationException(
                    "APP_PORT is outside valid range."
                );
            }

            String password = configuration.get("DATABASE_PASSWORD");

            if (password != null && password.length() < 16) {
                throw new ValidationException(
                    "Database password is too short."
                );
            }
        }
    }

    static class ConfigurationResolver {

        private final ConfigurationValidator validator;
        private final Map<String, String> defaults;

        ConfigurationResolver(
            ConfigurationValidator validator,
            Map<String, String> defaults
        ) {
            this.validator = validator;
            this.defaults = Map.copyOf(defaults);
        }

        Map<String, String> resolve(
            ConfigurationResource configMap,
            ConfigurationResource secret,
            Map<String, String> environment,
            Map<String, String> overrides
        ) {
            if (configMap.type() != ResourceType.CONFIG_MAP) {
                throw new ValidationException("Expected ConfigMap.");
            }

            if (secret != null && secret.type() != ResourceType.SECRET) {
                throw new ValidationException("Expected Secret.");
            }

            Map<String, String> candidate =
                new HashMap<>(defaults);

            // Precedence: defaults < ConfigMap < Secret
            // < environment < explicit runtime overrides.
            candidate.putAll(configMap.data());

            if (secret != null) {
                candidate.putAll(secret.data());
            }

            candidate.putAll(environment);
            candidate.putAll(overrides);

            validator.validate(candidate);

            return Map.copyOf(candidate);
        }
    }

    static class ApplicationRuntime {

        private final String applicationName;
        private final AtomicLong version = new AtomicLong(0);

        private volatile Map<String, String> configuration =
            Map.of();

        ApplicationRuntime(String applicationName) {
            this.applicationName = applicationName;
        }

        synchronized void reload(Map<String, String> candidate) {
            if (candidate.isEmpty()) {
                throw new ValidationException(
                    "Cannot activate empty configuration."
                );
            }

            // Immutable snapshots prevent partial updates.
            configuration = Map.copyOf(candidate);

            long newVersion = version.incrementAndGet();

            System.out.println(
                applicationName +
                " activated configuration version " +
                newVersion
            );
        }

        String get(String key) {
            String value = configuration.get(key);

            if (value == null) {
                throw new ConfigurationException(
                    "Configuration key unavailable: " + key
                );
            }

            return value;
        }

        Map<String, String> diagnostics() {
            Map<String, String> safe = new HashMap<>();

            configuration.forEach((key, value) -> {
                safe.put(
                    key,
                    key.matches(
                        ".*(PASSWORD|SECRET|TOKEN|PRIVATE_KEY).*"
                    )
                        ? "***REDACTED***"
                        : value
                );
            });

            return Map.copyOf(safe);
        }

        long currentVersion() {
            return version.get();
        }
    }

    static class SecretRotationService {

        private static final SecureRandom RANDOM =
            new SecureRandom();

        private static final char[] ALPHABET =
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789!@#$%^&*"
                .toCharArray();

        static String generatePassword(int length) {
            if (length < 16 || length > 128) {
                throw new ValidationException(
                    "Password length must be between 16 and 128."
                );
            }

            StringBuilder result = new StringBuilder(length);

            for (int i = 0; i < length; i++) {
                result.append(
                    ALPHABET[RANDOM.nextInt(ALPHABET.length)]
                );
            }

            return result.toString();
        }
    }

    public static void main(String[] args) {

        try {
            Identity administrator = new Identity(
                "platform-admin",
                EnumSet.allOf(Permission.class)
            );

            Identity applicationIdentity = new Identity(
                "payment-api",
                EnumSet.of(Permission.READ)
            );

            ConfigurationRepository repository =
                new ConfigurationRepository(
                    new RoleBasedAccessPolicy()
                );

            ConfigurationResource configMap =
                new ConfigurationResource(
                    "payment-config",
                    "production",
                    ResourceType.CONFIG_MAP,
                    Map.of(
                        "APP_PORT", "8443",
                        "DATABASE_HOST", "postgres.internal",
                        "DATABASE_NAME", "payments",
                        "LOG_LEVEL", "INFO",
                        "CACHE_ENABLED", "true"
                    ),
                    false,
                    1,
                    Map.of("environment", "production")
                );

            ConfigurationResource secret =
                new ConfigurationResource(
                    "payment-secret",
                    "production",
                    ResourceType.SECRET,
                    Map.of(
                        "DATABASE_USER", "payment_service",
                        "DATABASE_PASSWORD",
                        "Initial-Payment-Password-2026"
                    ),
                    false,
                    1,
                    Map.of()
                );

            repository.create(configMap, administrator);
            repository.create(secret, administrator);

            ConfigurationResource loadedConfig =
                repository.read(
                    "production",
                    "payment-config",
                    ResourceType.CONFIG_MAP,
                    applicationIdentity
                );

            ConfigurationResource loadedSecret =
                repository.read(
                    "production",
                    "payment-secret",
                    ResourceType.SECRET,
                    applicationIdentity
                );

            ConfigurationValidator validator =
                new ProductionConfigurationValidator(
                    Set.of(
                        "APP_PORT",
                        "DATABASE_HOST",
                        "DATABASE_NAME",
                        "DATABASE_PASSWORD"
                    )
                );

            ConfigurationResolver resolver =
                new ConfigurationResolver(
                    validator,
                    Map.of("LOG_LEVEL", "WARNING")
                );

            ApplicationRuntime application =
                new ApplicationRuntime("payment-api");

            Map<String, String> initialConfiguration =
                resolver.resolve(
                    loadedConfig,
                    loadedSecret,
                    Map.of("LOG_LEVEL", "DEBUG"),
                    Map.of()
                );

            application.reload(initialConfiguration);

            System.out.println("\nINITIAL CONFIGURATION");

            application.diagnostics().forEach(
                (key, value) ->
                    System.out.println(key + " = " + value)
            );

            System.out.println("\nCONFIGURATION PRECEDENCE");

            System.out.println(
                "LOG_LEVEL = " + application.get("LOG_LEVEL")
            );

            System.out.println("\nSECRET ROTATION");

            String rotatedPassword =
                SecretRotationService.generatePassword(32);

            ConfigurationResource rotatedSecret =
                repository.update(
                    "production",
                    "payment-secret",
                    Map.of(
                        "DATABASE_USER", "payment_service",
                        "DATABASE_PASSWORD", rotatedPassword
                    ),
                    administrator
                );

            Map<String, String> refreshed =
                resolver.resolve(
                    loadedConfig,
                    rotatedSecret,
                    Map.of(),
                    Map.of()
                );

            application.reload(refreshed);

            System.out.println(
                "Active version: " + application.currentVersion()
            );

            System.out.println("\nVALIDATION FAILURE");

            try {
                ConfigurationResource invalidConfig =
                    new ConfigurationResource(
                        "invalid-config",
                        "production",
                        ResourceType.CONFIG_MAP,
                        Map.of(
                            "APP_PORT", "99999",
                            "DATABASE_HOST", "localhost",
                            "DATABASE_NAME", "payments"
                        ),
                        false,
                        1,
                        Map.of()
                    );

                resolver.resolve(
                    invalidConfig,
                    rotatedSecret,
                    Map.of(),
                    Map.of()
                );

            } catch (ConfigurationException exception) {
                System.out.println(
                    "Configuration rejected: " + exception.getMessage()
                );

                System.out.println(
                    "Existing active version: " +
                    application.currentVersion()
                );
            }

            System.out.println("\nAUTHORIZATION FAILURE");

            try {
                repository.update(
                    "production",
                    "payment-secret",
                    Map.of("DATABASE_PASSWORD", "Unauthorized"),
                    applicationIdentity
                );

            } catch (AccessDeniedException exception) {
                System.out.println(exception.getMessage());
            }

            System.out.println("\nAUDIT TRAIL");

            for (AuditEvent event : repository.auditTrail()) {
                System.out.println(
                    event.timestamp() + " | " +
                    event.identity() + " | " +
                    event.operation() + " | " +
                    event.resource() + " | " +
                    event.result()
                );
            }

            System.out.println("\nEXECUTION COMPLETED");

        } catch (ConfigurationException exception) {
            System.err.println(
                "Fatal configuration error: " + exception.getMessage()
            );

            System.exit(1);
        }
    }
}
