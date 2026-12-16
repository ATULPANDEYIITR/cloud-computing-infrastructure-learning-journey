import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Instant;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;

public class CICDPipeline {

    private static final Set<String> VALID_ENVIRONMENTS = Set.of(
        "development",
        "staging",
        "production"
    );

    private final String pipelineId;
    private final String environment;
    private final boolean failTests;

    private String status = "PENDING";

    private final List<Map<String, String>> stages =
        new ArrayList<>();

    private Map<String, Object> artifact;

    public CICDPipeline(
        String environment,
        boolean failTests
    ) {
        if (!VALID_ENVIRONMENTS.contains(environment)) {
            throw new IllegalArgumentException(
                "Invalid deployment environment."
            );
        }

        this.pipelineId = UUID.randomUUID().toString();
        this.environment = environment;
        this.failTests = failTests;
    }

    private void log(String message) {
        System.out.println(
            "[" + Instant.now() + "] " + message
        );
    }

    private void recordStage(
        String name,
        String stageStatus,
        String message
    ) {
        Map<String, String> stage = new LinkedHashMap<>();

        stage.put("name", name);
        stage.put("status", stageStatus);
        stage.put("message", message);
        stage.put("timestamp", Instant.now().toString());

        stages.add(stage);

        log(name + ": " + stageStatus + " - " + message);
    }

    private String generateChecksum(String content)
        throws NoSuchAlgorithmException {

        MessageDigest digest = MessageDigest.getInstance("SHA-256");

        byte[] hash = digest.digest(
            content.getBytes(StandardCharsets.UTF_8)
        );

        StringBuilder result = new StringBuilder();

        for (byte value : hash) {
            result.append(
                String.format("%02x", value & 0xff)
            );
        }

        return result.toString();
    }

    private void build() throws Exception {
        Map<String, String> source = new LinkedHashMap<>();

        source.put("application", "demo-application");
        source.put("version", "1.0.0");
        source.put("environment", environment);

        String content = source.toString();
        String checksum = generateChecksum(content);

        artifact = new LinkedHashMap<>();

        artifact.put("name", "application-1.0.0.json");
        artifact.put("checksum", checksum);
        artifact.put("content", source);

        recordStage(
            "BUILD",
            "SUCCESS",
            "Artifact created. SHA256: " + checksum
        );
    }

    private void test() throws Exception {
        if (artifact == null) {
            throw new IllegalStateException(
                "Testing requires a successful build."
            );
        }

        Map<String, Boolean> tests = new LinkedHashMap<>();

        tests.put("unit_test", !failTests);
        tests.put("integration_test", true);
        tests.put("security_check", true);
        tests.put("configuration_check", true);

        long passed = tests.values()
            .stream()
            .filter(Boolean::booleanValue)
            .count();

        int total = tests.size();

        if (passed != total) {
            recordStage(
                "TEST",
                "FAILED",
                passed + "/" + total + " checks passed."
            );

            throw new IllegalStateException(
                "Automated tests failed."
            );
        }

        recordStage(
            "TEST",
            "SUCCESS",
            "All " + total + " automated checks passed."
        );
    }

    private void packageArtifact() {
        if (artifact == null) {
            throw new IllegalStateException(
                "Packaging requires a successful build."
            );
        }

        artifact.put("package_status", "READY");

        recordStage(
            "PACKAGE",
            "SUCCESS",
            "Application artifact packaged successfully."
        );
    }

    private void deploy() {
        if (artifact == null ||
            !"READY".equals(artifact.get("package_status"))) {

            throw new IllegalStateException(
                "Deployment blocked: artifact not packaged."
            );
        }

        Map<String, String> deployment = new LinkedHashMap<>();

        deployment.put("environment", environment);
        deployment.put("status", "DEPLOYED");

        artifact.put("deployment", deployment);

        recordStage(
            "DEPLOY",
            "SUCCESS",
            "Application deployed to " + environment + "."
        );
    }

    private String escapeJson(String value) {
        return value
            .replace("\\", "\\\\")
            .replace("\"", "\\\"")
            .replace("\n", "\\n")
            .replace("\r", "\\r")
            .replace("\t", "\\t");
    }

    private void generateReport() {
        StringBuilder json = new StringBuilder();

        json.append("{\n");
        json.append("  \"pipeline_id\": \"")
            .append(pipelineId).append("\",\n");

        json.append("  \"environment\": \"")
            .append(environment).append("\",\n");

        json.append("  \"status\": \"")
            .append(status).append("\",\n");

        json.append("  \"stages\": [\n");

        for (int i = 0; i < stages.size(); i++) {
            Map<String, String> stage = stages.get(i);

            json.append("    {\n");
            json.append("      \"name\": \"")
                .append(escapeJson(stage.get("name")))
                .append("\",\n");

            json.append("      \"status\": \"")
                .append(escapeJson(stage.get("status")))
                .append("\",\n");

            json.append("      \"message\": \"")
                .append(escapeJson(stage.get("message")))
                .append("\",\n");

            json.append("      \"timestamp\": \"")
                .append(escapeJson(stage.get("timestamp")))
                .append("\"\n");

            json.append("    }");

            if (i + 1 < stages.size()) {
                json.append(",");
            }

            json.append("\n");
        }

        json.append("  ],\n");
        json.append("  \"artifact\": ");

        if (artifact == null) {
            json.append("null\n");
        } else {
            json.append("{\n");
            json.append("    \"name\": \"")
                .append(escapeJson(
                    String.valueOf(artifact.get("name"))
                ))
                .append("\",\n");

            json.append("    \"checksum\": \"")
                .append(escapeJson(
                    String.valueOf(artifact.get("checksum"))
                ))
                .append("\"\n");

            json.append("  }\n");
        }

        json.append("}\n");

        try {
            Files.writeString(
                Path.of("cicd_report.json"),
                json.toString(),
                StandardCharsets.UTF_8,
                StandardOpenOption.CREATE,
                StandardOpenOption.TRUNCATE_EXISTING,
                StandardOpenOption.WRITE
            );

            log("Pipeline report saved: cicd_report.json");

        } catch (IOException error) {
            System.err.println(
                "Report generation failed: " + error.getMessage()
            );
        }
    }

    public String run() {
        status = "RUNNING";

        log("Pipeline started: " + pipelineId);

        try {
            build();
            test();
            packageArtifact();
            deploy();

            status = "SUCCESS";

        } catch (Exception error) {
            status = "FAILED";

            log("Pipeline stopped: " + error.getMessage());

        } finally {
            generateReport();
        }

        return status;
    }

    private void printSummary() {
        System.out.println("\n========== PIPELINE SUMMARY ==========");
        System.out.println("Pipeline ID : " + pipelineId);
        System.out.println("Environment : " + environment);
        System.out.println("Status      : " + status);
        System.out.println("Stages      : " + stages.size());
        System.out.println("======================================");
    }

    public static void main(String[] args) {
        String environment = "staging";
        boolean failTests = false;

        try {
            for (int i = 0; i < args.length; i++) {
                switch (args[i]) {
                    case "--environment" -> {
                        if (i + 1 >= args.length) {
                            throw new IllegalArgumentException(
                                "Missing environment value."
                            );
                        }

                        environment = args[++i];
                    }

                    case "--fail-tests" -> failTests = true;

                    default -> throw new IllegalArgumentException(
                        "Unknown argument: " + args[i]
                    );
                }
            }

            CICDPipeline pipeline =
                new CICDPipeline(environment, failTests);

            String result = pipeline.run();

            pipeline.printSummary();

            System.exit(result.equals("SUCCESS") ? 0 : 1);

        } catch (IllegalArgumentException error) {
            System.err.println(
                "Configuration error: " + error.getMessage()
            );

            System.exit(2);
        }
    }
}
