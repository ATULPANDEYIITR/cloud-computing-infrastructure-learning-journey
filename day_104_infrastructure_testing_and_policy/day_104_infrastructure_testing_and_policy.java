/*
 * Infrastructure Testing and Policy-as-Code Validator.
 *
 * Java 17
 * Dependency: Jackson Databind 2.18.2
 */

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

public class InfrastructureValidator {

    private static final ObjectMapper MAPPER = new ObjectMapper();

    private static final Set<String> ALLOWED_TYPES = Set.of(
        "compute", "database", "storage", "network"
    );

    private static final Set<String> ALLOWED_ENVIRONMENTS = Set.of(
        "development", "staging", "production"
    );

    private static final Set<String> REQUIRED_TAGS = Set.of(
        "owner", "environment"
    );

    private static final Set<Integer> FORBIDDEN_PORTS = Set.of(
        22, 3389
    );

    private static final Set<Integer> ALLOWED_PUBLIC_PORTS = Set.of(
        80, 443
    );

    private static final int MAX_RESOURCES = 10000;
    private static final long MAX_FILE_SIZE = 10L * 1024 * 1024;

    private final List<Map<String, Object>> findings =
        new ArrayList<>();

    private void addFinding(
        String resourceId,
        String code,
        String severity,
        String message
    ) {
        Map<String, Object> finding = new LinkedHashMap<>();

        finding.put("resource_id", resourceId);
        finding.put("code", code);
        finding.put("severity", severity);
        finding.put("message", message);

        findings.add(finding);
    }

    private static boolean validString(JsonNode value) {
        return value != null &&
            value.isTextual() &&
            !value.asText().isBlank();
    }

    private void validateResource(JsonNode resource, int index) {

        if (!resource.isObject()) {
            addFinding(
                "index-" + index,
                "INVALID_RESOURCE",
                "ERROR",
                "Resource must be a JSON object."
            );
            return;
        }

        String resourceId = "index-" + index;

        if (validString(resource.get("id"))) {
            resourceId = resource.get("id").asText();
        } else {
            addFinding(
                resourceId,
                "INVALID_ID",
                "ERROR",
                "Resource ID must be a non-empty string."
            );
        }

        JsonNode typeNode = resource.get("type");

        if (!validString(typeNode) ||
            !ALLOWED_TYPES.contains(typeNode.asText())) {

            addFinding(
                resourceId,
                "INVALID_RESOURCE_TYPE",
                "ERROR",
                "Unsupported infrastructure resource type."
            );
            return;
        }

        String resourceType = typeNode.asText();

        JsonNode tags = resource.get("tags");

        if (tags == null || !tags.isObject()) {
            addFinding(
                resourceId,
                "INVALID_TAGS",
                "ERROR",
                "Tags must be a JSON object."
            );
            tags = MAPPER.createObjectNode();
        }

        for (String tag : REQUIRED_TAGS) {
            if (!validString(tags.get(tag))) {
                addFinding(
                    resourceId,
                    "MISSING_REQUIRED_TAG",
                    "ERROR",
                    "Required tag '" + tag + "' is missing or empty."
                );
            }
        }

        String environment = "";

        if (validString(tags.get("environment"))) {
            environment = tags.get("environment").asText();

            if (!ALLOWED_ENVIRONMENTS.contains(environment)) {
                addFinding(
                    resourceId,
                    "INVALID_ENVIRONMENT",
                    "ERROR",
                    "Environment must be development, staging, or production."
                );
            }
        }

        JsonNode publicNode = resource.get("public_access");

        boolean validPublic = publicNode != null &&
            publicNode.isBoolean();

        if (!validPublic) {
            addFinding(
                resourceId,
                "INVALID_PUBLIC_ACCESS",
                "ERROR",
                "public_access must be a boolean."
            );
        } else if (publicNode.asBoolean()) {

            if (resourceType.equals("database") ||
                resourceType.equals("storage")) {

                addFinding(
                    resourceId,
                    "PUBLIC_RESOURCE_EXPOSURE",
                    "ERROR",
                    "Database and storage resources must not be publicly accessible."
                );
            }

            if (environment.equals("production")) {
                addFinding(
                    resourceId,
                    "PUBLIC_PRODUCTION_RESOURCE",
                    "ERROR",
                    "Production resources must not be publicly accessible."
                );
            }
        }

        JsonNode encryption = resource.get("encryption_enabled");

        if (encryption == null || !encryption.isBoolean()) {
            addFinding(
                resourceId,
                "INVALID_ENCRYPTION_SETTING",
                "ERROR",
                "encryption_enabled must be a boolean."
            );
        } else if (
            (resourceType.equals("database") ||
             resourceType.equals("storage")) &&
            !encryption.asBoolean()
        ) {
            addFinding(
                resourceId,
                "ENCRYPTION_REQUIRED",
                "ERROR",
                "Database and storage resources require encryption."
            );
        }

        JsonNode portsNode = resource.get("open_ports");

        if (portsNode == null || !portsNode.isArray()) {
            addFinding(
                resourceId,
                "INVALID_PORT_LIST",
                "ERROR",
                "open_ports must be an array."
            );
            return;
        }

        Set<Integer> seenPorts = new HashSet<>();

        for (JsonNode portNode : portsNode) {

            if (!portNode.isIntegralNumber() ||
                !portNode.canConvertToInt()) {

                addFinding(
                    resourceId,
                    "INVALID_PORT",
                    "ERROR",
                    "Network ports must be integers between 1 and 65535."
                );
                continue;
            }

            int port = portNode.asInt();

            if (port < 1 || port > 65535) {
                addFinding(
                    resourceId,
                    "INVALID_PORT",
                    "ERROR",
                    "Network port is outside the valid range."
                );
                continue;
            }

            if (!seenPorts.add(port)) {
                addFinding(
                    resourceId,
                    "DUPLICATE_PORT",
                    "WARNING",
                    "Port " + port + " appears more than once."
                );
                continue;
            }

            if (FORBIDDEN_PORTS.contains(port)) {
                addFinding(
                    resourceId,
                    "ADMIN_PORT_EXPOSED",
                    "ERROR",
                    "Administrative port " + port +
                    " must not be exposed."
                );
            } else if (!ALLOWED_PUBLIC_PORTS.contains(port)) {
                addFinding(
                    resourceId,
                    "UNAPPROVED_PORT",
                    "WARNING",
                    "Port " + port +
                    " requires explicit security approval."
                );
            }
        }
    }

    public Map<String, Object> validate(JsonNode document) {

        findings.clear();

        if (document == null || !document.isObject()) {
            throw new IllegalArgumentException(
                "Input must be a JSON object."
            );
        }

        JsonNode resources = document.get("resources");

        if (resources == null || !resources.isArray()) {
            throw new IllegalArgumentException(
                "'resources' must be an array."
            );
        }

        if (resources.size() > MAX_RESOURCES) {
            throw new IllegalArgumentException(
                "Maximum supported resources: 10000."
            );
        }

        Set<String> seenIds = new HashSet<>();

        for (int i = 0; i < resources.size(); i++) {
            JsonNode resource = resources.get(i);

            if (resource.isObject() &&
                validString(resource.get("id"))) {

                String id = resource.get("id").asText();

                if (!seenIds.add(id)) {
                    addFinding(
                        id,
                        "DUPLICATE_RESOURCE_ID",
                        "ERROR",
                        "Resource IDs must be unique."
                    );
                }
            }

            validateResource(resource, i);
        }

        int errors = 0;
        int warnings = 0;

        for (Map<String, Object> finding : findings) {
            String severity = (String) finding.get("severity");

            if ("ERROR".equals(severity)) {
                errors++;
            } else if ("WARNING".equals(severity)) {
                warnings++;
            }
        }

        Map<String, Object> result = new LinkedHashMap<>();

        result.put("status", errors > 0 ? "FAILED" : "PASSED");
        result.put("total_resources", resources.size());
        result.put("total_findings", findings.size());
        result.put("errors", errors);
        result.put("warnings", warnings);
        result.put("findings", findings);

        return result;
    }

    public static void main(String[] args) {

        if (args.length != 1) {
            System.err.println(
                "Usage: java InfrastructureValidator <input.json>"
            );
            System.exit(2);
        }

        try {
            Path path = Path.of(args[0]);

            if (!Files.isRegularFile(path)) {
                throw new IOException(
                    "Input file does not exist or is not a regular file."
                );
            }

            if (Files.size(path) > MAX_FILE_SIZE) {
                throw new IOException(
                    "Input file exceeds the 10 MB limit."
                );
            }

            JsonNode document = MAPPER.readTree(path.toFile());

            if (document == null) {
                throw new IOException("Input JSON is empty.");
            }

            InfrastructureValidator validator =
                new InfrastructureValidator();

            Map<String, Object> result = validator.validate(document);

            System.out.println(
                MAPPER.writerWithDefaultPrettyPrinter()
                    .writeValueAsString(result)
            );

            System.exit(
                "FAILED".equals(result.get("status")) ? 1 : 0
            );

        } catch (IOException | IllegalArgumentException exception) {

            try {
                System.err.println(
                    MAPPER.writeValueAsString(Map.of(
                        "status", "INPUT_ERROR",
                        "message", exception.getMessage()
                    ))
                );
            } catch (IOException ignored) {
                System.err.println("Infrastructure validation failed.");
            }

            System.exit(2);
        }
    }
}
