/*
 * Infrastructure Testing and Policy-as-Code Validator.
 *
 * Dependency: nlohmann/json.hpp
 * Standard: C++17
 */

#include <algorithm>
#include <fstream>
#include <iostream>
#include <set>
#include <string>
#include <vector>
#include <filesystem>
#include <limits>

#include <nlohmann/json.hpp>

using json = nlohmann::json;
using namespace std;

const set<string> ALLOWED_TYPES = {
    "compute", "database", "storage", "network"
};

const set<string> ALLOWED_ENVIRONMENTS = {
    "development", "staging", "production"
};

const set<string> REQUIRED_TAGS = {
    "owner", "environment"
};

const set<int> FORBIDDEN_PORTS = {22, 3389};
const set<int> ALLOWED_PUBLIC_PORTS = {80, 443};

const size_t MAX_RESOURCES = 10000;
const uintmax_t MAX_FILE_SIZE = 10 * 1024 * 1024;

class InfrastructureValidator {
private:
    json findings = json::array();

    void addFinding(
        const string& resourceId,
        const string& code,
        const string& severity,
        const string& message
    ) {
        findings.push_back({
            {"resource_id", resourceId},
            {"code", code},
            {"severity", severity},
            {"message", message}
        });
    }

    static bool validString(const json& value) {
        return value.is_string() &&
               !value.get<string>().empty() &&
               value.get<string>().find_first_not_of(" \t\n\r") !=
               string::npos;
    }

    void validateResource(const json& resource, size_t index) {
        if (!resource.is_object()) {
            addFinding(
                "index-" + to_string(index),
                "INVALID_RESOURCE",
                "ERROR",
                "Resource must be a JSON object."
            );
            return;
        }

        string resourceId = "index-" + to_string(index);

        if (resource.contains("id") && validString(resource["id"])) {
            resourceId = resource["id"].get<string>();
        } else {
            addFinding(
                resourceId,
                "INVALID_ID",
                "ERROR",
                "Resource ID must be a non-empty string."
            );
        }

        if (!resource.contains("type") ||
            !resource["type"].is_string()) {
            addFinding(
                resourceId,
                "INVALID_RESOURCE_TYPE",
                "ERROR",
                "Unsupported infrastructure resource type."
            );
            return;
        }

        string resourceType = resource["type"].get<string>();

        if (ALLOWED_TYPES.find(resourceType) == ALLOWED_TYPES.end()) {
            addFinding(
                resourceId,
                "INVALID_RESOURCE_TYPE",
                "ERROR",
                "Unsupported infrastructure resource type."
            );
            return;
        }

        json tags = json::object();

        if (resource.contains("tags") && resource["tags"].is_object()) {
            tags = resource["tags"];
        } else {
            addFinding(
                resourceId,
                "INVALID_TAGS",
                "ERROR",
                "Tags must be a JSON object."
            );
        }

        for (const auto& tag : REQUIRED_TAGS) {
            if (!tags.contains(tag) || !validString(tags[tag])) {
                addFinding(
                    resourceId,
                    "MISSING_REQUIRED_TAG",
                    "ERROR",
                    "Required tag '" + tag + "' is missing or empty."
                );
            }
        }

        string environment;

        if (tags.contains("environment") &&
            validString(tags["environment"])) {
            environment = tags["environment"].get<string>();

            if (ALLOWED_ENVIRONMENTS.find(environment) ==
                ALLOWED_ENVIRONMENTS.end()) {
                addFinding(
                    resourceId,
                    "INVALID_ENVIRONMENT",
                    "ERROR",
                    "Environment must be development, staging, or production."
                );
            }
        }

        bool publicAccess = false;
        bool validPublicAccess = false;

        if (resource.contains("public_access") &&
            resource["public_access"].is_boolean()) {
            publicAccess = resource["public_access"].get<bool>();
            validPublicAccess = true;
        } else {
            addFinding(
                resourceId,
                "INVALID_PUBLIC_ACCESS",
                "ERROR",
                "public_access must be a boolean."
            );
        }

        if (validPublicAccess && publicAccess) {
            if (resourceType == "database" ||
                resourceType == "storage") {
                addFinding(
                    resourceId,
                    "PUBLIC_RESOURCE_EXPOSURE",
                    "ERROR",
                    "Database and storage resources must not be publicly accessible."
                );
            }

            if (environment == "production") {
                addFinding(
                    resourceId,
                    "PUBLIC_PRODUCTION_RESOURCE",
                    "ERROR",
                    "Production resources must not be publicly accessible."
                );
            }
        }

        if (!resource.contains("encryption_enabled") ||
            !resource["encryption_enabled"].is_boolean()) {
            addFinding(
                resourceId,
                "INVALID_ENCRYPTION_SETTING",
                "ERROR",
                "encryption_enabled must be a boolean."
            );
        } else if (
            (resourceType == "database" || resourceType == "storage") &&
            !resource["encryption_enabled"].get<bool>()
        ) {
            addFinding(
                resourceId,
                "ENCRYPTION_REQUIRED",
                "ERROR",
                "Database and storage resources require encryption."
            );
        }

        json ports = json::array();

        if (resource.contains("open_ports") &&
            resource["open_ports"].is_array()) {
            ports = resource["open_ports"];
        } else {
            addFinding(
                resourceId,
                "INVALID_PORT_LIST",
                "ERROR",
                "open_ports must be an array."
            );
        }

        set<int> seenPorts;

        for (const auto& portValue : ports) {
            if (!portValue.is_number_integer()) {
                addFinding(
                    resourceId,
                    "INVALID_PORT",
                    "ERROR",
                    "Network ports must be integers between 1 and 65535."
                );
                continue;
            }

            long long port = portValue.get<long long>();

            if (port < 1 || port > 65535) {
                addFinding(
                    resourceId,
                    "INVALID_PORT",
                    "ERROR",
                    "Network port is outside the valid range."
                );
                continue;
            }

            int validPort = static_cast<int>(port);

            if (!seenPorts.insert(validPort).second) {
                addFinding(
                    resourceId,
                    "DUPLICATE_PORT",
                    "WARNING",
                    "Port " + to_string(validPort) +
                    " appears more than once."
                );
                continue;
            }

            if (FORBIDDEN_PORTS.count(validPort)) {
                addFinding(
                    resourceId,
                    "ADMIN_PORT_EXPOSED",
                    "ERROR",
                    "Administrative port " + to_string(validPort) +
                    " must not be exposed."
                );
            } else if (!ALLOWED_PUBLIC_PORTS.count(validPort)) {
                addFinding(
                    resourceId,
                    "UNAPPROVED_PORT",
                    "WARNING",
                    "Port " + to_string(validPort) +
                    " requires explicit security approval."
                );
            }
        }
    }

public:
    json validate(const json& document) {
        findings = json::array();

        if (!document.is_object()) {
            throw runtime_error("Input must be a JSON object.");
        }

        if (!document.contains("resources") ||
            !document["resources"].is_array()) {
            throw runtime_error("'resources' must be an array.");
        }

        const auto& resources = document["resources"];

        if (resources.size() > MAX_RESOURCES) {
            throw runtime_error(
                "Maximum supported resources: 10000."
            );
        }

        set<string> seenIds;

        for (size_t i = 0; i < resources.size(); ++i) {
            const auto& resource = resources[i];

            if (resource.is_object() &&
                resource.contains("id") &&
                validString(resource["id"])) {

                string id = resource["id"].get<string>();

                if (!seenIds.insert(id).second) {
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

        for (const auto& finding : findings) {
            if (finding["severity"] == "ERROR") {
                ++errors;
            } else if (finding["severity"] == "WARNING") {
                ++warnings;
            }
        }

        return {
            {"status", errors > 0 ? "FAILED" : "PASSED"},
            {"total_resources", resources.size()},
            {"total_findings", findings.size()},
            {"errors", errors},
            {"warnings", warnings},
            {"findings", findings}
        };
    }
};

int main(int argc, char* argv[]) {
    if (argc != 2) {
        cerr << "Usage: infrastructure_validator <input.json>\n";
        return 2;
    }

    try {
        filesystem::path inputPath(argv[1]);

        if (!filesystem::exists(inputPath) ||
            !filesystem::is_regular_file(inputPath)) {
            throw runtime_error("Input file does not exist or is not a file.");
        }

        if (filesystem::file_size(inputPath) > MAX_FILE_SIZE) {
            throw runtime_error("Input file exceeds the 10 MB limit.");
        }

        ifstream input(inputPath, ios::binary);

        if (!input) {
            throw runtime_error("Unable to open input file.");
        }

        json document;

        input >> document;

        InfrastructureValidator validator;
        json result = validator.validate(document);

        cout << result.dump(2) << '\n';

        return result["status"] == "FAILED" ? 1 : 0;

    } catch (const json::exception& error) {
        cerr << json({
            {"status", "INPUT_ERROR"},
            {"message", error.what()}
        }).dump() << '\n';

        return 2;

    } catch (const exception& error) {
        cerr << json({
            {"status", "INPUT_ERROR"},
            {"message", error.what()}
        }).dump() << '\n';

        return 2;
    }
}
