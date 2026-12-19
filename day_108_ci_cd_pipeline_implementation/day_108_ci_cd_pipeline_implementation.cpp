/*
 * Day 108: CI/CD Pipeline Implementation
 * Implement an end-to-end delivery pipeline that validates source code, builds a container image, scans it, publishes an immutable artifact, and deploys only after required quality gates pass.
 *
 * C++17 companion implementation. The records are representative sample
 * telemetry, not connections to a cloud provider or production system.
 * Compile: g++ -std=c++17 -O2 -Wall -Wextra day_108_ci_cd_pipeline_implementation.cpp -o day108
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
    const std::string topic = "CI/CD Pipeline Implementation";
    const std::string objective = "Implement an end-to-end delivery pipeline that validates source code, builds a container image, scans it, publishes an immutable artifact, and deploys only after required quality gates pass.";
    const std::string mode = "pipeline";
    const std::vector<Record> records = {
    {"source-validation", "quality-gate", 1, 1, "PASS", "Checkout, dependency lockfile, and source validation completed."},
    {"unit-tests", "testing", 128, 128, "PASS", "128 unit tests passed; no test was skipped."},
    {"dependency-audit", "security", 0, 0, "PASS", "No blocking dependency advisories in the illustrative scan."},
    {"docker-build", "container", 1, 1, "PASS", "Built image with immutable commit identifier tag."},
    {"image-scan", "security", 0, 0, "PASS", "No critical image findings in the illustrative scan."},
    {"publish-and-deploy-staging", "release", 1, 1, "PASS", "Published image digest and deployed to staging after all gates passed."}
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

    std::cout << "DAY 108 | " << topic << "\n";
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
