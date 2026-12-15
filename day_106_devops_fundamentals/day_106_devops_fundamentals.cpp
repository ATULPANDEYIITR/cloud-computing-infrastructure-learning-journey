#include <algorithm>
#include <cctype>
#include <iostream>
#include <regex>
#include <stdexcept>
#include <string>
#include <vector>

/*
 * DevOps Fundamentals: Lifecycle Readiness and Feedback Simulator.
 *
 * C++17 implementation covering:
 * - DevOps collaboration
 * - Automated build, testing, and security
 * - Independent code review
 * - Deployment and rollback
 * - Monitoring and continuous improvement
 */

struct DevOpsChange {
    std::string changeId;
    std::string service;
    std::string owner;
    std::string reviewer;

    bool buildPassed;
    bool testsPassed;
    bool securityPassed;
    bool approved;
    bool deploymentHealthy;

    int feedbackCount;
};

bool validIdentifier(const std::string& value) {
    static const std::regex pattern("^[A-Za-z0-9_-]{1,64}$");
    return std::regex_match(value, pattern);
}

std::string normalize(const std::string& value) {
    std::string result = value;

    std::transform(
        result.begin(),
        result.end(),
        result.begin(),
        [](unsigned char c) {
            return static_cast<char>(std::tolower(c));
        }
    );

    return result;
}

void validateChange(const DevOpsChange& change) {
    if (!validIdentifier(change.changeId)) {
        throw std::invalid_argument("Invalid change ID.");
    }

    if (!validIdentifier(change.service)) {
        throw std::invalid_argument("Invalid service name.");
    }

    if (change.owner.empty() || change.owner.size() > 100) {
        throw std::invalid_argument("Invalid owner.");
    }

    if (change.reviewer.empty() || change.reviewer.size() > 100) {
        throw std::invalid_argument("Invalid reviewer.");
    }

    if (normalize(change.owner) == normalize(change.reviewer)) {
        throw std::invalid_argument(
            "Independent review is required."
        );
    }

    if (change.feedbackCount < 0 ||
        change.feedbackCount > 1000000) {
        throw std::invalid_argument("Invalid feedback count.");
    }
}

std::string booleanText(bool value) {
    return value ? "true" : "false";
}

std::string jsonEscape(const std::string& value) {
    std::string result;

    for (unsigned char c : value) {
        switch (c) {
            case '"':
                result += "\\\"";
                break;
            case '\\':
                result += "\\\\";
                break;
            case '\n':
                result += "\\n";
                break;
            case '\r':
                result += "\\r";
                break;
            case '\t':
                result += "\\t";
                break;
            default:
                if (c < 0x20) {
                    throw std::invalid_argument(
                        "Control characters are not allowed."
                    );
                }
                result += static_cast<char>(c);
        }
    }

    return result;
}

std::string evaluateChange(const DevOpsChange& change) {
    validateChange(change);

    std::vector<std::string> blockers;

    if (!change.buildPassed) {
        blockers.push_back("build gate failed or incomplete");
    }

    if (!change.testsPassed) {
        blockers.push_back("tests gate failed or incomplete");
    }

    if (!change.securityPassed) {
        blockers.push_back("security gate failed or incomplete");
    }

    if (!change.approved) {
        blockers.push_back("approval gate failed or incomplete");
    }

    std::string buildStatus =
        change.buildPassed ? "PASSED" : "FAILED";

    std::string testStatus =
        change.testsPassed ? "PASSED" : "FAILED";

    std::string securityStatus =
        change.securityPassed ? "PASSED" : "FAILED";

    std::string reviewStatus =
        change.approved ? "APPROVED" : "PENDING";

    std::string releaseStatus = "PENDING";
    std::string deployStatus = "PENDING";
    std::string operateStatus = "PENDING";
    std::string monitorStatus = "PENDING";

    std::string deploymentStatus = "BLOCKED";
    std::string overallStatus = "BLOCKED";

    if (blockers.empty()) {
        releaseStatus = "READY";

        if (change.deploymentHealthy) {
            deploymentStatus = "SUCCESS";
            overallStatus = "SUCCESS";

            deployStatus = "COMPLETED";
            operateStatus = "ACTIVE";
            monitorStatus = "HEALTHY";
        } else {
            deploymentStatus = "ROLLED_BACK";
            overallStatus = "ROLLBACK_REQUIRED";

            deployStatus = "ROLLED_BACK";
            operateStatus = "PREVIOUS VERSION ACTIVE";
            monitorStatus = "UNHEALTHY";

            blockers.push_back(
                "Deployment health check failed."
            );
        }
    }

    std::string feedbackAction =
        change.feedbackCount > 0
            ? std::to_string(change.feedbackCount) +
              " feedback item(s) require analysis and prioritization."
            : "No feedback items reported.";

    std::string nextAction =
        deploymentStatus == "SUCCESS"
            ? "Continue monitoring and collect operational feedback."
            : "Investigate failures, resolve blockers, and repeat the lifecycle.";

    std::string result;

    result += "{\n";
    result += "  \"change\": {\n";
    result += "    \"change_id\": \"" +
              jsonEscape(change.changeId) + "\",\n";
    result += "    \"service\": \"" +
              jsonEscape(change.service) + "\",\n";
    result += "    \"owner\": \"" +
              jsonEscape(change.owner) + "\",\n";
    result += "    \"reviewer\": \"" +
              jsonEscape(change.reviewer) + "\"\n";
    result += "  },\n";

    result += "  \"devops_lifecycle\": {\n";
    result += "    \"plan\": \"COMPLETED\",\n";
    result += "    \"code\": \"COMPLETED\",\n";
    result += "    \"build\": \"" + buildStatus + "\",\n";
    result += "    \"test\": \"" + testStatus + "\",\n";
    result += "    \"security\": \"" + securityStatus + "\",\n";
    result += "    \"review\": \"" + reviewStatus + "\",\n";
    result += "    \"release\": \"" + releaseStatus + "\",\n";
    result += "    \"deploy\": \"" + deployStatus + "\",\n";
    result += "    \"operate\": \"" + operateStatus + "\",\n";
    result += "    \"monitor\": \"" + monitorStatus + "\"\n";
    result += "  },\n";

    result += "  \"collaboration\": {\n";
    result += "    \"independent_review\": true,\n";
    result += "    \"owner\": \"" +
              jsonEscape(change.owner) + "\",\n";
    result += "    \"reviewer\": \"" +
              jsonEscape(change.reviewer) + "\"\n";
    result += "  },\n";

    result += "  \"automation\": {\n";
    result += "    \"build\": " +
              booleanText(change.buildPassed) + ",\n";
    result += "    \"testing\": " +
              booleanText(change.testsPassed) + ",\n";
    result += "    \"security_scanning\": " +
              booleanText(change.securityPassed) + ",\n";
    result += "    \"automated_deployment_health_check\": " +
              booleanText(change.deploymentHealthy) + "\n";
    result += "  },\n";

    result += "  \"deployment_status\": \"" +
              deploymentStatus + "\",\n";

    result += "  \"overall_status\": \"" +
              overallStatus + "\",\n";

    result += "  \"feedback_loop\": {\n";
    result += "    \"feedback_count\": " +
              std::to_string(change.feedbackCount) + ",\n";
    result += "    \"improvement_required\": " +
              booleanText(change.feedbackCount > 0) + ",\n";
    result += "    \"action\": \"" +
              feedbackAction + "\"\n";
    result += "  },\n";

    result += "  \"blockers\": [";

    for (std::size_t i = 0; i < blockers.size(); ++i) {
        if (i > 0) {
            result += ", ";
        }

        result += "\"" + blockers[i] + "\"";
    }

    result += "],\n";

    result += "  \"next_action\": \"" +
              nextAction + "\"\n";

    result += "}\n";

    return result;
}

int main() {
    try {
        const DevOpsChange change{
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
        };

        std::cout << evaluateChange(change);
        return 0;

    } catch (const std::exception& error) {
        std::cerr << "{\"error\": \""
                  << jsonEscape(error.what())
                  << "\"}\n";

        return 1;
    }
}
