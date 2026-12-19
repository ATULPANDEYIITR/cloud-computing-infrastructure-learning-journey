/**
 * Day 108: CI/CD Pipeline Implementation
 * Implement an end-to-end delivery pipeline that validates source code, builds a container image, scans it, publishes an immutable artifact, and deploys only after required quality gates pass.
 *
 * Java 17 implementation of the same deterministic learning scenario.
 * Compile: javac Day108Scenario.java
 * Run: java Day108Scenario
 */
import java.util.LinkedHashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

public class Day108Scenario {
    private record Record(String name, String group, double observed,
                          double threshold, String status, String detail) {}

    private static boolean isProblem(String status) {
        return List.of("FAIL", "FAILED", "ERROR", "FATAL", "CRITICAL",
                       "DEAD_LETTER").contains(status);
    }
    private static boolean isWarning(String status) {
        return status.equals("WARN") || status.equals("WARNING");
    }

    public static void main(String[] args) {
        String topic = "CI/CD Pipeline Implementation";
        String objective = "Implement an end-to-end delivery pipeline that validates source code, builds a container image, scans it, publishes an immutable artifact, and deploys only after required quality gates pass.";
        String mode = "pipeline";
        List<Record> records = List.of(
            new Record("source-validation", "quality-gate", 1, 1, "PASS", "Checkout, dependency lockfile, and source validation completed."),
            new Record("unit-tests", "testing", 128, 128, "PASS", "128 unit tests passed; no test was skipped."),
            new Record("dependency-audit", "security", 0, 0, "PASS", "No blocking dependency advisories in the illustrative scan."),
            new Record("docker-build", "container", 1, 1, "PASS", "Built image with immutable commit identifier tag."),
            new Record("image-scan", "security", 0, 0, "PASS", "No critical image findings in the illustrative scan."),
            new Record("publish-and-deploy-staging", "release", 1, 1, "PASS", "Published image digest and deployed to staging after all gates passed.")
        );

        // Input validation and aggregation are separate so that bad evidence
        // cannot silently influence the resulting operational report.
        Set<String> names = new HashSet<>();
        Map<String, Integer> groups = new LinkedHashMap<>();
        int failures = 0, warnings = 0;
        double total = 0.0, maximum = Double.NEGATIVE_INFINITY;

        for (Record row : records) {
            if (row.name() == null || row.name().isBlank() ||
                !names.add(row.name())) {
                throw new IllegalArgumentException("Names must be non-empty and unique.");
            }
            if (row.status() == null || row.status().isBlank()) {
                throw new IllegalArgumentException("Status cannot be empty.");
            }
            groups.merge(row.group(), 1, Integer::sum);
            total += row.observed();
            maximum = Math.max(maximum, row.observed());
            if (isProblem(row.status())) failures++;
            if (isWarning(row.status())) warnings++;
        }

        System.out.printf("DAY 108 | %s%n", topic);
        System.out.println(objective);
        System.out.println("-".repeat(72));
        System.out.println("Analysis mode: " + mode);
        System.out.printf("Records: %d | failures: %d | warnings: %d%n",
                          records.size(), failures, warnings);
        System.out.printf("Mean observed value: %.3f | maximum: %.3f%n",
                          total / records.size(), maximum);

        System.out.println("\nGroup totals:");
        groups.forEach((group, count) ->
            System.out.printf("  %s: %d%n", group, count));

        System.out.println("\nEvidence records:");
        for (Record row : records) {
            System.out.printf("- %s [%s] %.3f / threshold %.3f :: %s%n",
                row.name(), row.status(), row.observed(), row.threshold(), row.detail());
        }

        String result = failures > 0 ? "ACTION REQUIRED" :
                        warnings > 0 ? "REVIEW WARNINGS" : "REVIEW COMPLETE";
        System.out.println("\nScenario result: " + result);
    }
}
