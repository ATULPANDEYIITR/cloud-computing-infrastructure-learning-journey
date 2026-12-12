import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.time.Instant;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Reusable Automation Engine.
 * Java 17 implementation with RBAC, templates, handlers,
 * environment-backed secrets, validation, and audit logging.
 */
public class AutomationEngine {

    private static final Pattern IDENTIFIER =
            Pattern.compile("^[a-zA-Z0-9_-]{1,64}$");

    private static final Pattern PLACEHOLDER =
            Pattern.compile("\\{\\{([a-zA-Z_][a-zA-Z0-9_]*)\\}\\}");

    private static final SecureRandom RANDOM = new SecureRandom();

    static class AutomationException extends RuntimeException {
        AutomationException(String message) {
            super(message);
        }
    }

    static class AuthorizationException extends AutomationException {
        AuthorizationException(String message) {
            super(message);
        }
    }

    static class ValidationException extends AutomationException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class VaultException extends AutomationException {
        VaultException(String message) {
            super(message);
        }
    }

    record Role(String name, Set<String> permissions) {}

    record Template(
            String name,
            String handler,
            String permission,
            String message,
            String secretName,
            boolean enabled
    ) {}

    record ExecutionResult(
            String executionId,
            String template,
            String handler,
            String status,
            String output,
            String timestamp
    ) {}

    @FunctionalInterface
    interface AutomationHandler {
        String execute(String message, String secret);
    }

    static class SecretVault {

        String get(String secretName) {
            validateIdentifier(secretName);

            String value = System.getenv(secretName);

            if (value == null || value.isBlank()) {
                throw new VaultException(
                        "Required secret '" + secretName + "' is unavailable."
                );
            }

            if (value.length() > 4096) {
                throw new VaultException("Secret exceeds permitted size.");
            }

            return value;
        }
    }

    static class HandlerRegistry {

        private final Map<String, AutomationHandler> handlers =
                new HashMap<>();

        void register(String name, AutomationHandler handler) {
            validateIdentifier(name);

            if (handlers.containsKey(name)) {
                throw new ValidationException(
                        "Handler already registered."
                );
            }

            if (handler == null) {
                throw new ValidationException("Handler cannot be null.");
            }

            handlers.put(name, handler);
        }

        String execute(
                String name,
                String message,
                String secret
        ) {
            AutomationHandler handler = handlers.get(name);

            if (handler == null) {
                throw new ValidationException("Unknown handler.");
            }

            return handler.execute(message, secret);
        }

        boolean contains(String name) {
            return handlers.containsKey(name);
        }
    }

    private final Map<String, Role> roles = new HashMap<>();
    private final Map<String, Template> templates = new HashMap<>();
    private final List<Map<String, String>> auditLog = new ArrayList<>();

    private final SecretVault vault = new SecretVault();
    private final HandlerRegistry registry = new HandlerRegistry();

    public AutomationEngine() {
        initializeRoles();
        initializeHandlers();
        initializeTemplates();
    }

    private static void validateIdentifier(String value) {
        if (value == null || !IDENTIFIER.matcher(value).matches()) {
            throw new ValidationException("Invalid identifier.");
        }
    }

    private void initializeRoles() {
        roles.put(
                "admin",
                new Role(
                        "admin",
                        Set.of("run:notify", "run:report", "manage:*")
                )
        );

        roles.put(
                "operator",
                new Role("operator", Set.of("run:notify"))
        );

        roles.put(
                "analyst",
                new Role("analyst", Set.of("run:report"))
        );
    }

    private void initializeHandlers() {
        registry.register(
                "notify",
                (message, secret) -> {
                    if (secret == null || secret.isEmpty()) {
                        throw new VaultException(
                                "Notification authentication unavailable."
                        );
                    }

                    return "{\"handler\":\"notify\","
                            + "\"delivery\":\"simulated\","
                            + "\"authenticated\":true,"
                            + "\"message\":\"" + jsonEscape(message) + "\"}";
                }
        );

        registry.register(
                "report",
                (message, secret) ->
                        "{\"handler\":\"report\","
                                + "\"status\":\"generated\","
                                + "\"message\":\""
                                + jsonEscape(message) + "\"}"
        );
    }

    private void initializeTemplates() {
        templates.put(
                "welcome",
                new Template(
                        "welcome",
                        "notify",
                        "run:notify",
                        "Welcome, {{name}}. Your automation request was processed.",
                        "AUTOMATION_SECRET_NOTIFY",
                        true
                )
        );

        templates.put(
                "daily-report",
                new Template(
                        "daily-report",
                        "report",
                        "run:report",
                        "Daily automation report for {{name}}.",
                        null,
                        true
                )
        );
    }

    private boolean hasPermission(String roleName, String permission) {
        Role role = roles.get(roleName);

        return role != null &&
                (role.permissions().contains(permission)
                        || role.permissions().contains("manage:*"));
    }

    public void registerTemplate(Template template, String roleName) {
        if (!hasPermission(roleName, "manage:*")) {
            throw new AuthorizationException(
                    "Template management permission denied."
            );
        }

        validateIdentifier(template.name());
        validateIdentifier(template.handler());

        if (templates.containsKey(template.name())) {
            throw new ValidationException("Template already exists.");
        }

        if (!registry.contains(template.handler())) {
            throw new ValidationException("Unknown handler.");
        }

        if (template.message() == null ||
                template.message().length() > 2000) {
            throw new ValidationException("Invalid template message.");
        }

        if (template.secretName() != null) {
            validateIdentifier(template.secretName());
        }

        templates.put(template.name(), template);
    }

    private static String renderTemplate(
            String message,
            Map<String, String> values
    ) {
        Matcher matcher = PLACEHOLDER.matcher(message);
        StringBuffer output = new StringBuffer();

        while (matcher.find()) {
            String key = matcher.group(1);
            String value = values.get(key);

            if (value == null) {
                throw new ValidationException(
                        "Missing template variable: " + key
                );
            }

            if (value.length() > 500 ||
                    value.chars().anyMatch(c ->
                            c < 32 && c != '\t')) {
                throw new ValidationException("Invalid template value.");
            }

            matcher.appendReplacement(
                    output,
                    Matcher.quoteReplacement(value)
            );
        }

        matcher.appendTail(output);

        if (output.toString().contains("{{") ||
                output.toString().contains("}}")) {
            throw new ValidationException(
                    "Unresolved template placeholder."
            );
        }

        return output.toString();
    }

    private static String jsonEscape(String input) {
        StringBuilder result = new StringBuilder();

        for (char c : input.toCharArray()) {
            switch (c) {
                case '"' -> result.append("\\\"");
                case '\\' -> result.append("\\\\");
                case '\n' -> result.append("\\n");
                case '\r' -> result.append("\\r");
                case '\t' -> result.append("\\t");
                default -> {
                    if (c < 32) {
                        throw new ValidationException(
                                "Invalid control character."
                        );
                    }
                    result.append(c);
                }
            }
        }

        return result.toString();
    }

    private static String generateExecutionId() {
        byte[] bytes = new byte[16];
        RANDOM.nextBytes(bytes);

        StringBuilder result = new StringBuilder();

        for (byte value : bytes) {
            result.append(String.format("%02x", value & 0xff));
        }

        return result.toString();
    }

    public ExecutionResult execute(
            String templateName,
            String roleName,
            String name
    ) {
        String executionId = generateExecutionId();
        String timestamp = Instant.now().toString();

        try {
            validateIdentifier(templateName);
            validateIdentifier(roleName);

            if (name == null || name.isBlank() ||
                    name.length() > 500 ||
                    name.chars().anyMatch(c -> c < 32 && c != '\t')) {
                throw new ValidationException("Invalid name.");
            }

            Template template = templates.get(templateName);

            if (template == null || !template.enabled()) {
                throw new ValidationException("Template unavailable.");
            }

            if (!hasPermission(roleName, template.permission())) {
                throw new AuthorizationException(
                        "Role lacks execution permission."
                );
            }

            String message = renderTemplate(
                    template.message(),
                    Map.of("name", name.trim())
            );

            String secret = template.secretName() == null
                    ? ""
                    : vault.get(template.secretName());

            String output = registry.execute(
                    template.handler(),
                    message,
                    secret
            );

            ExecutionResult result = new ExecutionResult(
                    executionId,
                    templateName,
                    template.handler(),
                    "success",
                    output,
                    timestamp
            );

            audit(result, roleName);
            return result;

        } catch (AutomationException exception) {
            audit(new ExecutionResult(
                    executionId,
                    templateName,
                    "unknown",
                    "failed",
                    exception.getMessage(),
                    timestamp
            ), roleName);

            throw exception;
        }
    }

    private void audit(ExecutionResult result, String roleName) {
        Map<String, String> entry = new HashMap<>();

        entry.put("executionId", result.executionId());
        entry.put("template", result.template());
        entry.put("role", roleName);
        entry.put("status", result.status());
        entry.put("timestamp", result.timestamp());

        auditLog.add(Map.copyOf(entry));
    }

    public List<Map<String, String>> getAuditLog() {
        return List.copyOf(auditLog);
    }

    public void listTemplates() {
        System.out.println("Available automation templates:");

        for (Template template : templates.values()) {
            System.out.printf(
                    "%s | handler=%s | permission=%s | enabled=%s%n",
                    template.name(),
                    template.handler(),
                    template.permission(),
                    template.enabled()
            );
        }
    }

    private static void printResult(ExecutionResult result) {
        System.out.println("{");
        System.out.println("  \"executionId\": \""
                + jsonEscape(result.executionId()) + "\",");
        System.out.println("  \"template\": \""
                + jsonEscape(result.template()) + "\",");
        System.out.println("  \"handler\": \""
                + jsonEscape(result.handler()) + "\",");
        System.out.println("  \"status\": \""
                + jsonEscape(result.status()) + "\",");
        System.out.println("  \"output\": \""
                + jsonEscape(result.output()) + "\",");
        System.out.println("  \"timestamp\": \""
                + jsonEscape(result.timestamp()) + "\"");
        System.out.println("}");
    }

    public static void main(String[] args) {
        try {
            AutomationEngine engine = new AutomationEngine();

            if (args.length == 1 && args[0].equals("list")) {
                engine.listTemplates();
                return;
            }

            if (args.length != 4 || !args[0].equals("run")) {
                System.err.println(
                        "Usage:\n"
                                + "  java AutomationEngine list\n"
                                + "  java AutomationEngine run "
                                + "<template> <role> <name>"
                );

                System.exit(2);
            }

            ExecutionResult result = engine.execute(
                    args[1],
                    args[2],
                    args[3]
            );

            printResult(result);

        } catch (AutomationException exception) {
            System.err.println("ERROR: " + exception.getMessage());
            System.exit(1);

        } catch (Exception exception) {
            System.err.println("Unexpected automation failure.");
            System.exit(1);
        }
    }
}
