/*
 * Day 109: Monitoring Fundamentals
 * Collect infrastructure and application measurements, compare them with warning and critical thresholds, and turn raw telemetry into actionable health signals.
 *
 * C++17 companion implementation. The records are representative sample
 * telemetry, not connections to a cloud provider or production system.
 * Compile: g++ -std=c++17 -O2 -Wall -Wextra day_109_monitoring_fundamentals.cpp -o day109
 */
#include <algorithm>
#include <iomanip>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

struct Record {
    std::string name;
    std::string group;
    double observed;
    double threshold;
    std::string status;
    std::string detail;
};

bool isProblem(const std::string& status) {
    return status == "FAIL" || status == "FAILED" || status == "ERROR" ||
           status == "FATAL" || status == "CRITICAL" || status == "DEAD_LETTER";
}
bool isWarning(const std::string& status) {
    return status == "WARN" || status == "WARNING";
}

int main() {
    const std::string topic = "Monitoring Fundamentals";
    const std::string objective = "Collect infrastructure and application measurements, compare them with warning and critical thresholds, and turn raw telemetry into actionable health signals.";
    const std::string mode = "monitoring";
    const std::vector<Record> records = {
    {"api-cpu-utilization", "compute", 82, 75, "WARNING", "CPU is above the warning threshold but below the critical threshold."},
    {"worker-memory-utilization", "compute", 71, 80, "NORMAL", "Memory headroom is adequate."},
    {"persistent-disk-utilization", "storage", 88, 80, "WARNING", "Disk usage requires capacity planning before it reaches the critical limit."},
    {"api-p95-latency", "application", 260, 200, "WARNING", "95th percentile latency is above the service target."},
    {"api-error-rate", "application", 0.7, 1, "NORMAL", "Error rate remains below the warning threshold."},
    {"service-availability", "reliability", 99.97, 99.9, "NORMAL", "Availability is above the 99.9 percent objective."}
    };

    // Validate identity and measurements before producing the summary.
    std::map<std::string, bool> names;
    std::map<std::string, int> groups;
    int failures = 0, warnings = 0;
    double totalObserved = 0.0;
    double maxObserved = 0.0;

    for (const auto& row : records) {
        if (row.name.empty() || names.count(row.name)) {
            throw std::runtime_error("Record names must be non-empty and unique.");
        }
        if (row.status.empty()) throw std::runtime_error("Status cannot be empty.");
        names[row.name] = true;
        groups[row.group]++;
        totalObserved += row.observed;
        maxObserved = std::max(maxObserved, row.observed);
        failures += isProblem(row.status) ? 1 : 0;
        warnings += isWarning(row.status) ? 1 : 0;
    }

    std::cout << "DAY 109 | " << topic << "\n";
    std::cout << objective << "\n" << std::string(72, '-') << "\n";
    std::cout << "Analysis mode: " << mode << "\n";
    std::cout << "Records: " << records.size()
              << " | failures: " << failures
              << " | warnings: " << warnings << "\n";
    std::cout << "Mean observed value: " << std::fixed << std::setprecision(3)
              << totalObserved / records.size()
              << " | maximum: " << maxObserved << "\n";

    std::cout << "\nGroup totals:\n";
    for (const auto& item : groups) {
        std::cout << "  " << item.first << ": " << item.second << "\n";
    }

    std::cout << "\nEvidence records:\n";
    for (const auto& row : records) {
        std::cout << "- " << row.name << " [" << row.status << "] "
                  << row.observed << " / threshold " << row.threshold
                  << " :: " << row.detail << "\n";
    }

    std::cout << "\nScenario result: "
              << (failures ? "ACTION REQUIRED" :
                  warnings ? "REVIEW WARNINGS" : "REVIEW COMPLETE") << "\n";
    return 0;
}
