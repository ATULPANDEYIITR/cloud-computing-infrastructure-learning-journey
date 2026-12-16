#include <iostream>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>
#include <map>
#include <iomanip>
#include <chrono>
#include <ctime>
#include <random>
#include <stdexcept>
#include <functional>

using namespace std;

struct Stage {
    string name;
    string status;
    string message;
};

class CICDPipeline {
private:
    string pipelineId;
    string environment;
    string status;
    bool failTests;

    vector<Stage> stages;

    bool artifactCreated = false;
    bool artifactPackaged = false;
    string checksum;

    string generateId() {
        random_device rd;
        mt19937_64 generator(rd());

        stringstream ss;
        ss << hex << generator();

        return ss.str();
    }

    string timestamp() {
        auto now = chrono::system_clock::now();
        time_t current = chrono::system_clock::to_time_t(now);

        tm utc{};

#ifdef _WIN32
        gmtime_s(&utc, &current);
#else
        gmtime_r(&current, &utc);
#endif

        stringstream ss;
        ss << put_time(&utc, "%Y-%m-%dT%H:%M:%SZ");

        return ss.str();
    }

    void recordStage(
        const string& name,
        const string& stageStatus,
        const string& message
    ) {
        stages.push_back({
            name,
            stageStatus,
            message
        });

        cout << "[" << timestamp() << "] "
             << name << ": " << stageStatus
             << " - " << message << endl;
    }

    void build() {
        string source =
            "application=demo-application;"
            "version=1.0.0;"
            "environment=" + environment;

        checksum = to_string(
            hash<string>{}(source)
        );

        artifactCreated = true;

        recordStage(
            "BUILD",
            "SUCCESS",
            "Application artifact created. Checksum: " + checksum
        );
    }

    void test() {
        if (!artifactCreated) {
            throw runtime_error("Testing requires a successful build.");
        }

        map<string, bool> tests = {
            {"unit_test", !failTests},
            {"integration_test", true},
            {"security_check", true},
            {"configuration_check", true}
        };

        int passed = 0;

        for (const auto& test : tests) {
            if (test.second) {
                passed++;
            }
        }

        int total = static_cast<int>(tests.size());

        if (passed != total) {
            recordStage(
                "TEST",
                "FAILED",
                to_string(passed) + "/" +
                to_string(total) + " checks passed."
            );

            throw runtime_error("Automated tests failed.");
        }

        recordStage(
            "TEST",
            "SUCCESS",
            "All automated checks passed."
        );
    }

    void package() {
        if (!artifactCreated) {
            throw runtime_error("Packaging requires a build.");
        }

        artifactPackaged = true;

        recordStage(
            "PACKAGE",
            "SUCCESS",
            "Application artifact packaged successfully."
        );
    }

    void deploy() {
        if (!artifactPackaged) {
            throw runtime_error(
                "Deployment blocked: artifact not packaged."
            );
        }

        recordStage(
            "DEPLOY",
            "SUCCESS",
            "Application deployed to " + environment + "."
        );
    }

    void generateReport() {
        ofstream file(
            "cicd_report.json",
            ios::out | ios::trunc
        );

        if (!file.is_open()) {
            cerr << "Unable to generate pipeline report." << endl;
            return;
        }

        file << "{\n";
        file << "  \"pipeline_id\": \"" << pipelineId << "\",\n";
        file << "  \"environment\": \"" << environment << "\",\n";
        file << "  \"status\": \"" << status << "\",\n";
        file << "  \"stages\": [\n";

        for (size_t i = 0; i < stages.size(); i++) {
            file << "    {\n";
            file << "      \"name\": \"" << stages[i].name << "\",\n";
            file << "      \"status\": \"" << stages[i].status << "\",\n";
            file << "      \"message\": \"" << stages[i].message << "\"\n";
            file << "    }";

            if (i + 1 < stages.size()) {
                file << ",";
            }

            file << "\n";
        }

        file << "  ],\n";
        file << "  \"artifact_checksum\": \"" << checksum << "\"\n";
        file << "}\n";

        if (!file.good()) {
            cerr << "Error writing pipeline report." << endl;
            return;
        }

        cout << "Pipeline report saved: cicd_report.json" << endl;
    }

public:
    CICDPipeline(
        const string& env,
        bool simulateFailure
    ) : environment(env), failTests(simulateFailure) {

        const vector<string> valid = {
            "development",
            "staging",
            "production"
        };

        bool found = false;

        for (const auto& item : valid) {
            if (item == environment) {
                found = true;
                break;
            }
        }

        if (!found) {
            throw invalid_argument("Invalid deployment environment.");
        }

        pipelineId = generateId();
        status = "PENDING";
    }

    string run() {
        status = "RUNNING";

        cout << "Pipeline started: " << pipelineId << endl;

        try {
            build();
            test();
            package();
            deploy();

            status = "SUCCESS";

        } catch (const exception& error) {
            status = "FAILED";

            cerr << "Pipeline stopped: "
                 << error.what() << endl;
        }

        generateReport();

        return status;
    }

    void printSummary() const {
        cout << "\n========== PIPELINE SUMMARY ==========\n";
        cout << "Pipeline ID : " << pipelineId << endl;
        cout << "Environment : " << environment << endl;
        cout << "Status      : " << status << endl;
        cout << "Stages      : " << stages.size() << endl;
        cout << "======================================\n";
    }
};

int main(int argc, char* argv[]) {
    string environment = "staging";
    bool failTests = false;

    try {
        for (int i = 1; i < argc; i++) {
            string argument = argv[i];

            if (argument == "--environment") {
                if (i + 1 >= argc) {
                    throw invalid_argument(
                        "Missing environment value."
                    );
                }

                environment = argv[++i];

            } else if (argument == "--fail-tests") {
                failTests = true;

            } else {
                throw invalid_argument(
                    "Unknown argument: " + argument
                );
            }
        }

        CICDPipeline pipeline(environment, failTests);

        string result = pipeline.run();

        pipeline.printSummary();

        return result == "SUCCESS" ? 0 : 1;

    } catch (const exception& error) {
        cerr << "Configuration error: "
             << error.what() << endl;

        return 2;
    }
}
