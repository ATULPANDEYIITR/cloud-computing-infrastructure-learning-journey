/**
 * Day 109: Monitoring Fundamentals
 * Collect infrastructure and application measurements, compare them with warning and critical thresholds, and turn raw telemetry into actionable health signals.
 *
 * Java 17 implementation of the same deterministic learning scenario.
 * Compile: javac Day109Scenario.java
 * Run: java Day109Scenario
 */
import java.util.LinkedHashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

public class Day109Scenario {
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
        String topic = "Monitoring Fundamentals";
        String objective = "Collect infrastructure and application measurements, compare them with warning and critical thresholds, and turn raw telemetry into actionable health signals.";
        String mode = "monitoring";
        List<Record> records = List.of(
            new Record("api-cpu-utilization", "compute", 82, 75, "WARNING", "CPU is above the warning threshold but below the critical threshold."),
            new Record("worker-memory-utilization", "compute", 71, 80, "NORMAL", "Memory headroom is adequate."),
            new Record("persistent-disk-utilization", "storage", 88, 80, "WARNING", "Disk usage requires capacity planning before it reaches the critical limit."),
            new Record("api-p95-latency", "application", 260, 200, "WARNING", "95th percentile latency is above the service target."),
            new Record("api-error-rate", "application", 0.7, 1, "NORMAL", "Error rate remains below the warning threshold."),
            new Record("service-availability", "reliability", 99.97, 99.9, "NORMAL", "Availability is above the 99.9 percent objective.")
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

        System.out.printf("DAY 109 | %s%n", topic);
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
