import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.regex.Pattern;

/**
 * DevOps Fundamentals: Lifecycle Readiness and Feedback Simulator.
 *
 * Java 17 implementation.
 *
 * Covers:
 * - DevOps culture and collaboration
 * - Automated integration and testing
 * - Security and approval gates
 * - Continuous delivery and deployment
 * - Monitoring and feedback loops
 */

public class DevOpsFundamentals {

    private static final Pattern IDENTIFIER =
            Pattern.compile("^[A-Za-z0-9_-]{1,64}$");

    static final class DevOpsChange {

        private final String changeId;
        private final String service;
        private final String owner;
        private final String reviewer;

        private final boolean buildPassed;
        private final boolean testsPassed;
        private final boolean securityPassed;
        private final boolean approved;
        private final boolean deploymentHealthy;

        private final int feedbackCount;

        DevOpsChange(
                String changeId,
                String service,
                String owner,
                String reviewer,
                boolean buildPassed,
                boolean testsPassed,
                boolean securityPassed,
                boolean approved,
                boolean deploymentHealthy,
                int feedbackCount
        ) {
            this.changeId = changeId;
            this.service = service;
            this.owner = owner;
            this.reviewer = reviewer;
            this.buildPassed = buildPassed;
            this.testsPassed = testsPassed;
            this.securityPassed = securityPassed;
            this.approved = approved;
            this.deploymentHealthy = deploymentHealthy;
            this.feedbackCount = feedbackCount;
        }
    }

    private static void validate(DevOpsChange change) {

        if (change == null) {
            throw new IllegalArgumentException(
                    "Change cannot be null."
            );
        }

        if (!IDENTIFIER.matcher(change.changeId).matches()) {
            throw new IllegalArgumentException(
                    "Invalid change ID."
            );
        }

        if (!IDENTIFIER.matcher(change.service).matches()) {
            throw new IllegalArgumentException(
                    "Invalid service name."
            );
        }

        validatePerson(change.owner, "owner");
        validatePerson(change.reviewer, "reviewer");

        if (change.owner.equalsIgnoreCase(change.reviewer)) {
            throw new IllegalArgumentException(
                    "Independent review is required."
            );
        }

        if (change.feedbackCount < 0 ||
                change.feedbackCount > 1_000_000) {
            throw new IllegalArgumentException(
                    "Invalid feedback count."
            );
        }
    }

    private static void validatePerson(
            String value,
            String field
    ) {
        if (value == null ||
                value.isBlank() ||
                value.length() > 100) {
            throw new IllegalArgumentException(
                    "Invalid " + field + "."
            );
        }
    }

    private static Map<String, Object> evaluate(
            DevOpsChange change
    ) {

        validate(change);

        List<String> blockers = new ArrayList<>();

        if (!change.buildPassed) {
            blockers.add("build gate failed or incomplete");
        }

        if (!change.testsPassed) {
            blockers.add("tests gate failed or incomplete");
        }

        if (!change.securityPassed) {
            blockers.add("security gate failed or incomplete");
        }

        if (!change.approved) {
            blockers.add("approval gate failed or incomplete");
        }

        String deploymentStatus = "BLOCKED";
        String overallStatus = "BLOCKED";

        String release = "PENDING";
        String deploy = "PENDING";
        String operate = "PENDING";
        String monitor = "PENDING";

        if (blockers.isEmpty()) {

            release = "READY";

            if (change.deploymentHealthy) {
                deploymentStatus = "SUCCESS";
                overallStatus = "SUCCESS";

                deploy = "COMPLETED";
                operate = "ACTIVE";
                monitor = "HEALTHY";

            } else {
                deploymentStatus = "ROLLED_BACK";
                overallStatus = "ROLLBACK_REQUIRED";

                deploy = "ROLLED_BACK";
                operate = "PREVIOUS VERSION ACTIVE";
                monitor = "UNHEALTHY";

                blockers.add(
                        "Deployment health check failed."
                );
            }
        }

        Map<String, Object> result = new LinkedHashMap<>();

        Map<String, Object> changeInfo = new LinkedHashMap<>();
        changeInfo.put("change_id", change.changeId);
        changeInfo.put("service", change.service);
        changeInfo.put("owner", change.owner);
        changeInfo.put("reviewer", change.reviewer);

        Map<String, Object> lifecycle = new LinkedHashMap<>();
        lifecycle.put("plan", "COMPLETED");
        lifecycle.put("code", "COMPLETED");
        lifecycle.put(
                "build",
                change.buildPassed ? "PASSED" : "FAILED"
        );
        lifecycle.put(
                "test",
                change.testsPassed ? "PASSED" : "FAILED"
        );
        lifecycle.put(
                "security",
                change.securityPassed ? "PASSED" : "FAILED"
        );
        lifecycle.put(
                "review",
                change.approved ? "APPROVED" : "PENDING"
        );
        lifecycle.put("release", release);
        lifecycle.put("deploy", deploy);
        lifecycle.put("operate", operate);
        lifecycle.put("monitor", monitor);

        Map<String, Object> collaboration = new LinkedHashMap<>();
        collaboration.put("independent_review", true);
        collaboration.put("owner", change.owner);
        collaboration.put("reviewer", change.reviewer);

        Map<String, Object> automation = new LinkedHashMap<>();
        automation.put("build", change.buildPassed);
        automation.put("testing", change.testsPassed);
        automation.put("security_scanning", change.securityPassed);
        automation.put(
                "automated_deployment_health_check",
                change.deploymentHealthy
        );

        boolean improvementRequired = change.feedbackCount > 0;

        Map<String, Object> feedback = new LinkedHashMap<>();
        feedback.put("feedback_count", change.feedbackCount);
        feedback.put("improvement_required", improvementRequired);
        feedback.put(
                "action",
                improvementRequired
                        ? change.feedbackCount +
                          " feedback item(s) require analysis and prioritization."
                        : "No feedback items reported."
        );

        result.put("change", changeInfo);
        result.put("devops_lifecycle", lifecycle);
        result.put("collaboration", collaboration);
        result.put("automation", automation);
        result.put("deployment_status", deploymentStatus);
        result.put("overall_status", overallStatus);
        result.put("feedback_loop", feedback);
        result.put("blockers", blockers);
        result.put(
                "next_action",
                deploymentStatus.equals("SUCCESS")
                        ? "Continue monitoring and collect operational feedback."
                        : "Investigate failures, resolve blockers, and repeat the lifecycle."
        );

        return result;
    }

    private static String escapeJson(String value) {
        StringBuilder result = new StringBuilder();

        for (char c : value.toCharArray()) {
            switch (c) {
                case '"':
                    result.append("\\\"");
                    break;
                case '\\':
                    result.append("\\\\");
                    break;
                case '\n':
                    result.append("\\n");
                    break;
                case '\r':
                    result.append("\\r");
                    break;
                case '\t':
                    result.append("\\t");
                    break;
                default:
                    if (c < 0x20) {
                        throw new IllegalArgumentException(
                                "Unsupported control character."
                        );
                    }
                    result.append(c);
            }
        }

        return result.toString();
    }

    private static String toJson(Object value, int depth) {

        String indent = "    ".repeat(depth);
        String childIndent = "    ".repeat(depth + 1);

        if (value instanceof String) {
            return "\"" + escapeJson((String) value) + "\"";
        }

        if (value instanceof Number ||
                value instanceof Boolean) {
            return value.toString();
        }

        if (value instanceof Map<?, ?> map) {

            if (map.isEmpty()) {
                return "{}";
            }

            StringBuilder output = new StringBuilder("{\n");

            int index = 0;

            for (Map.Entry<?, ?> entry : map.entrySet()) {
                output.append(childIndent)
                        .append(toJson(entry.getKey().toString(), 0))
                        .append(": ")
                        .append(toJson(entry.getValue(), depth + 1));

                if (++index < map.size()) {
                    output.append(",");
                }

                output.append("\n");
            }

            return output.append(indent).append("}").toString();
        }

        if (value instanceof List<?> list) {

            if (list.isEmpty()) {
                return "[]";
            }

            StringBuilder output = new StringBuilder("[\n");

            for (int i = 0; i < list.size(); i++) {
                output.append(childIndent)
                        .append(toJson(list.get(i), depth + 1));

                if (i < list.size() - 1) {
                    output.append(",");
                }

                output.append("\n");
            }

            return output.append(indent).append("]").toString();
        }

        throw new IllegalArgumentException(
                "Unsupported JSON value."
        );
    }

    public static void main(String[] args) {

        try {

            DevOpsChange change = new DevOpsChange(
                    "CHG-1001",
                    "payment-api",
                    "developer-01",
                    "reviewer-01",
                    true,
                    true,
                    true,
                    true,
                    true,
                    3
            );

            Map<String, Object> result = evaluate(change);

            System.out.println(toJson(result, 0));

        } catch (IllegalArgumentException error) {

            System.err.println(
                    toJson(
                            Map.of("error", error.getMessage()),
                            0
                    )
            );

            System.exit(1);
        }
    }
}
