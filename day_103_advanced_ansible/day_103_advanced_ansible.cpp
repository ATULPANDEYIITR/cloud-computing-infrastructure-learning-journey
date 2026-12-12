#include <algorithm>
#include <chrono>
#include <cstdlib>
#include <functional>
#include <iomanip>
#include <iostream>
#include <map>
#include <random>
#include <regex>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

using namespace std;

class AutomationError : public runtime_error {
public:
    using runtime_error::runtime_error;
};

class AuthorizationError : public AutomationError {
public:
    using AutomationError::AutomationError;
};

class ValidationError : public AutomationError {
public:
    using AutomationError::AutomationError;
};

class VaultError : public AutomationError {
public:
    using AutomationError::AutomationError;
};

struct Role {
    string name;
    set<string> permissions;
};

struct Template {
    string name;
    string handler;
    string permission;
    string message;
    string secretName;
    bool enabled;
};

struct ExecutionResult {
    string executionId;
    string templateName;
    string handler;
    string status;
    string output;
    string timestamp;
};

class SecretVault {
public:
    string get(const string& name) const {
        static const regex validName("^[a-zA-Z0-9_-]{1,64}$");

        if (!regex_match(name, validName)) {
            throw ValidationError("Invalid secret reference.");
        }

        const char* value = getenv(name.c_str());

        if (value == nullptr || string(value).empty()) {
            throw VaultError(
                "Required secret '" + name + "' is unavailable."
            );
        }

        string secret(value);

        if (secret.size() > 4096) {
            throw VaultError("Secret exceeds permitted size.");
        }

        return secret;
    }
};

class HandlerRegistry {
public:
    using Handler = function<string(const string&, const string&)>;

    void registerHandler(const string& name, Handler handler) {
        validateIdentifier(name);

        if (handlers.count(name)) {
            throw ValidationError("Handler already registered.");
        }

        handlers.emplace(name, move(handler));
    }

    string execute(
        const string& name,
        const string& message,
        const string& secret = ""
    ) const {
        auto it = handlers.find(name);

        if (it == handlers.end()) {
            throw ValidationError("Unknown handler.");
        }

        return it->second(message, secret);
    }

private:
    map<string, Handler> handlers;

    static void validateIdentifier(const string& value) {
        static const regex pattern("^[a-zA-Z0-9_-]{1,64}$");

        if (!regex_match(value, pattern)) {
            throw ValidationError("Invalid identifier.");
        }
    }
};

class AutomationEngine {
private:
    map<string, Role> roles;
    map<string, Template> templates;
    HandlerRegistry registry;
    SecretVault vault;
    vector<string> auditLog;

    static void validateIdentifier(const string& value) {
        static const regex pattern("^[a-zA-Z0-9_-]{1,64}$");

        if (!regex_match(value, pattern)) {
            throw ValidationError("Invalid identifier.");
        }
    }

    static string generateId() {
        random_device rd;
        mt19937_64 generator(rd());
        uniform_int_distribution<unsigned long long> distribution;

        stringstream stream;
        stream << hex << distribution(generator);
        return stream.str();
    }

    static string currentTimestamp() {
        auto now = chrono::system_clock::now();
        time_t timestamp = chrono::system_clock::to_time_t(now);

        tm utc{};

#ifdef _WIN32
        gmtime_s(&utc, &timestamp);
#else
        gmtime_r(&timestamp, &utc);
#endif

        stringstream stream;
        stream << put_time(&utc, "%Y-%m-%dT%H:%M:%SZ");
        return stream.str();
    }

    bool hasPermission(
        const string& roleName,
        const string& permission
    ) const {
        auto it = roles.find(roleName);

        if (it == roles.end()) {
            return false;
        }

        const auto& permissions = it->second.permissions;

        return permissions.count(permission) ||
               permissions.count("manage:*");
    }

    static string renderTemplate(
        const string& message,
        const string& name
    ) {
        string output = message;
        const string placeholder = "{{name}}";

        size_t position = 0;

        while ((position = output.find(placeholder, position))
               != string::npos) {
            output.replace(position, placeholder.size(), name);
            position += name.size();
        }

        if (output.find("{{") != string::npos ||
            output.find("}}") != string::npos) {
            throw ValidationError("Unresolved template placeholder.");
        }

        return output;
    }

    void initialize() {
        roles.emplace("admin", Role{
            "admin", {"run:notify", "run:report", "manage:*"}
        });

        roles.emplace("operator", Role{
            "operator", {"run:notify"}
        });

        roles.emplace("analyst", Role{
            "analyst", {"run:report"}
        });

        templates.emplace("welcome", Template{
            "welcome",
            "notify",
            "run:notify",
            "Welcome, {{name}}. Your automation request was processed.",
            "AUTOMATION_SECRET_NOTIFY",
            true
        });

        templates.emplace("daily-report", Template{
            "daily-report",
            "report",
            "run:report",
            "Daily automation report for {{name}}.",
            "",
            true
        });

        registry.registerHandler(
            "notify",
            [](const string& message, const string& secret) {
                if (secret.empty()) {
                    throw VaultError("Notification authentication unavailable.");
                }

                return string(
                    "{\"handler\":\"notify\","
                    "\"delivery\":\"simulated\","
                    "\"authenticated\":true,"
                    "\"message\":\""
                ) + message + "\"}";
            }
        );

        registry.registerHandler(
            "report",
            [](const string& message, const string&) {
                return string(
                    "{\"handler\":\"report\","
                    "\"status\":\"generated\","
                    "\"message\":\""
                ) + message + "\"}";
            }
        );
    }

    static string jsonEscape(const string& input) {
        string output;

        for (unsigned char c : input) {
            switch (c) {
                case '"': output += "\\\""; break;
                case '\\': output += "\\\\"; break;
                case '\n': output += "\\n"; break;
                case '\r': output += "\\r"; break;
                case '\t': output += "\\t"; break;
                default:
                    if (c < 32) {
                        throw ValidationError(
                            "Control characters are not allowed."
                        );
                    }
                    output += static_cast<char>(c);
            }
        }

        return output;
    }

public:
    AutomationEngine() {
        initialize();
    }

    ExecutionResult execute(
        const string& templateName,
        const string& roleName,
        const string& name
    ) {
        const string executionId = generateId();
        const string timestamp = currentTimestamp();

        try {
            validateIdentifier(templateName);
            validateIdentifier(roleName);

            if (name.empty() || name.size() > 500) {
                throw ValidationError("Invalid name.");
            }

            for (unsigned char c : name) {
                if (c < 32) {
                    throw ValidationError("Invalid name.");
                }
            }

            auto it = templates.find(templateName);

            if (it == templates.end() || !it->second.enabled) {
                throw ValidationError("Template unavailable.");
            }

            const Template& item = it->second;

            if (!hasPermission(roleName, item.permission)) {
                throw AuthorizationError(
                    "Role lacks execution permission."
                );
            }

            string message = renderTemplate(item.message, name);

            string secret;

            if (!item.secretName.empty()) {
                secret = vault.get(item.secretName);
            }

            string output = registry.execute(
                item.handler,
                message,
                secret
            );

            ExecutionResult result{
                executionId,
                templateName,
                item.handler,
                "success",
                output,
                timestamp
            };

            auditLog.push_back(
                executionId + "|" + roleName + "|success|" + timestamp
            );

            return result;

        } catch (const AutomationError&) {
            auditLog.push_back(
                executionId + "|" + roleName + "|failed|" + timestamp
            );
            throw;
        }
    }

    void listTemplates() const {
        cout << "Available automation templates:\n";

        for (const auto& entry : templates) {
            const Template& item = entry.second;

            cout << item.name
                 << " | handler=" << item.handler
                 << " | permission=" << item.permission
                 << " | enabled=" << boolalpha << item.enabled
                 << '\n';
        }
    }

    static void printResult(const ExecutionResult& result) {
        cout << "{\n"
             << "  \"executionId\": \""
             << jsonEscape(result.executionId) << "\",\n"
             << "  \"template\": \""
             << jsonEscape(result.templateName) << "\",\n"
             << "  \"handler\": \""
             << jsonEscape(result.handler) << "\",\n"
             << "  \"status\": \""
             << jsonEscape(result.status) << "\",\n"
             << "  \"output\": \""
             << jsonEscape(result.output) << "\",\n"
             << "  \"timestamp\": \""
             << jsonEscape(result.timestamp) << "\"\n"
             << "}\n";
    }
};

int main(int argc, char* argv[]) {
    try {
        AutomationEngine engine;

        if (argc == 2 && string(argv[1]) == "list") {
            engine.listTemplates();
            return 0;
        }

        if (
            argc != 5 ||
            string(argv[1]) != "run"
        ) {
            cerr
                << "Usage:\n"
                << "  automation list\n"
                << "  automation run <template> <role> <name>\n";
            return 2;
        }

        ExecutionResult result = engine.execute(
            argv[2],
            argv[3],
            argv[4]
        );

        AutomationEngine::printResult(result);
        return 0;

    } catch (const AutomationError& error) {
        cerr << "ERROR: " << error.what() << '\n';
        return 1;

    } catch (const exception& error) {
        cerr << "Unexpected failure: " << error.what() << '\n';
        return 1;
    }
}
