#include <algorithm>
#include <cctype>
#include <iostream>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

/*
 * ConfigMaps and Secrets: C++17 Configuration Governance Engine
 *
 * Demonstrates:
 * - Typed configuration resources
 * - Configuration validation
 * - Secret classification
 * - Environment precedence
 * - Namespace isolation
 * - Access-control enforcement
 * - Versioned updates
 * - Atomic runtime reload
 * - Secret redaction
 */

using namespace std;

enum class ResourceType {
    ConfigMap,
    Secret
};

enum class Permission {
    Read,
    Write,
    Delete
};

class ConfigurationError : public runtime_error {
public:
    explicit ConfigurationError(const string& message)
        : runtime_error(message) {}
};

struct Identity {
    string name;
    set<Permission> permissions;

    bool has(Permission permission) const {
        return permissions.count(permission) > 0;
    }
};

struct ConfigurationResource {
    string name;
    string namespaceName;
    ResourceType type;
    map<string, string> data;
    bool immutable = false;
    unsigned long version = 1;

    ConfigurationResource(
        string resourceName,
        string resourceNamespace,
        ResourceType resourceType,
        map<string, string> resourceData,
        bool isImmutable = false
    )
        : name(move(resourceName)),
          namespaceName(move(resourceNamespace)),
          type(resourceType),
          data(move(resourceData)),
          immutable(isImmutable) {

        validate();
    }

    void validate() const {
        if (name.empty() || namespaceName.empty()) {
            throw ConfigurationError(
                "Resource name and namespace are required."
            );
        }

        if (data.empty()) {
            throw ConfigurationError(
                "Configuration resource cannot be empty."
            );
        }

        for (const auto& [key, value] : data) {
            if (key.empty()) {
                throw ConfigurationError("Empty configuration key.");
            }

            if (!(isalpha(static_cast<unsigned char>(key[0])) ||
                  key[0] == '_')) {
                throw ConfigurationError("Invalid configuration key.");
            }

            for (unsigned char character : key) {
                if (!(isalnum(character) || character == '_')) {
                    throw ConfigurationError("Invalid configuration key.");
                }
            }
        }
    }

    string identifier() const {
        return namespaceName + "/" + name;
    }
};

class ConfigurationStore {
private:
    map<string, ConfigurationResource> resources;

    vector<string> audit;

    static string resourceKey(
        const string& namespaceName,
        const string& name
    ) {
        return namespaceName + "/" + name;
    }

    static void authorize(
        const Identity& identity,
        Permission permission
    ) {
        if (!identity.has(permission)) {
            throw ConfigurationError(
                "Access denied for identity: " + identity.name
            );
        }
    }

    void record(
        const Identity& identity,
        const string& operation,
        const string& resource
    ) {
        audit.push_back(
            identity.name + " | " +
            operation + " | " +
            resource
        );
    }

public:
    void create(
        const ConfigurationResource& resource,
        const Identity& identity
    ) {
        authorize(identity, Permission::Write);

        const string key = resource.identifier();

        if (resources.count(key)) {
            throw ConfigurationError("Resource already exists: " + key);
        }

        resources.emplace(key, resource);

        record(identity, "CREATE", key);
    }

    ConfigurationResource read(
        const string& namespaceName,
        const string& name,
        ResourceType expectedType,
        const Identity& identity
    ) {
        authorize(identity, Permission::Read);

        const string key = resourceKey(namespaceName, name);

        auto iterator = resources.find(key);

        if (iterator == resources.end()) {
            throw ConfigurationError("Resource not found: " + key);
        }

        if (iterator->second.type != expectedType) {
            throw ConfigurationError("Resource type mismatch.");
        }

        record(identity, "READ", key);

        return iterator->second;
    }

    ConfigurationResource update(
        const string& namespaceName,
        const string& name,
        map<string, string> newData,
        const Identity& identity
    ) {
        authorize(identity, Permission::Write);

        const string key = resourceKey(namespaceName, name);

        auto iterator = resources.find(key);

        if (iterator == resources.end()) {
            throw ConfigurationError("Resource not found.");
        }

        const ConfigurationResource& current = iterator->second;

        if (current.immutable) {
            throw ConfigurationError("Resource is immutable.");
        }

        ConfigurationResource replacement(
            current.name,
            current.namespaceName,
            current.type,
            move(newData),
            current.immutable
        );

        replacement.version = current.version + 1;

        // Replace only after the replacement passes validation.
        iterator->second = replacement;

        record(identity, "UPDATE", key);

        return replacement;
    }

    void remove(
        const string& namespaceName,
        const string& name,
        const Identity& identity
    ) {
        authorize(identity, Permission::Delete);

        const string key = resourceKey(namespaceName, name);

        if (resources.erase(key) == 0) {
            throw ConfigurationError("Resource not found.");
        }

        record(identity, "DELETE", key);
    }

    const vector<string>& getAudit() const {
        return audit;
    }
};

class ConfigurationPolicy {
private:
    set<string> requiredKeys;

public:
    explicit ConfigurationPolicy(set<string> required)
        : requiredKeys(move(required)) {}

    void validate(const map<string, string>& config) const {
        for (const auto& key : requiredKeys) {
            auto iterator = config.find(key);

            if (
                iterator == config.end() ||
                iterator->second.empty()
            ) {
                throw ConfigurationError(
                    "Missing required key: " + key
                );
            }
        }

        const int port = stoi(config.at("APP_PORT"));

        if (port < 1 || port > 65535) {
            throw ConfigurationError("APP_PORT is outside valid range.");
        }

        if (config.count("DATABASE_PASSWORD")) {
            if (config.at("DATABASE_PASSWORD").size() < 16) {
                throw ConfigurationError(
                    "Database password is too short."
                );
            }
        }
    }
};

class ConfigurationResolver {
private:
    ConfigurationPolicy policy;
    map<string, string> defaults;

public:
    ConfigurationResolver(
        ConfigurationPolicy validationPolicy,
        map<string, string> defaultValues
    )
        : policy(move(validationPolicy)),
          defaults(move(defaultValues)) {}

    map<string, string> resolve(
        const ConfigurationResource& configMap,
        const ConfigurationResource& secret,
        const map<string, string>& environment,
        const map<string, string>& overrides = {}
    ) const {
        if (configMap.type != ResourceType::ConfigMap) {
            throw ConfigurationError("Expected ConfigMap.");
        }

        if (secret.type != ResourceType::Secret) {
            throw ConfigurationError("Expected Secret.");
        }

        map<string, string> result = defaults;

        // Configuration precedence from lowest to highest.
        auto merge = [&result](const map<string, string>& source) {
            for (const auto& [key, value] : source) {
                result[key] = value;
            }
        };

        merge(configMap.data);
        merge(secret.data);
        merge(environment);
        merge(overrides);

        policy.validate(result);

        return result;
    }
};

class ApplicationRuntime {
private:
    string applicationName;
    map<string, string> configuration;
    unsigned long version = 0;

public:
    explicit ApplicationRuntime(string name)
        : applicationName(move(name)) {}

    void reload(map<string, string> candidate) {
        // Candidate configuration is validated before activation.
        if (candidate.empty()) {
            throw ConfigurationError("Empty runtime configuration.");
        }

        configuration.swap(candidate);
        ++version;

        cout << applicationName
             << " configuration activated: v"
             << version << '\n';
    }

    string get(const string& key) const {
        auto iterator = configuration.find(key);

        if (iterator == configuration.end()) {
            throw ConfigurationError("Unknown configuration key.");
        }

        return iterator->second;
    }

    void display() const {
        cout << "\nAPPLICATION DIAGNOSTICS\n";

        for (const auto& [key, value] : configuration) {
            const bool sensitive =
                key.find("PASSWORD") != string::npos ||
                key.find("SECRET") != string::npos ||
                key.find("TOKEN") != string::npos ||
                key.find("KEY") != string::npos;

            cout << key << " = "
                 << (sensitive ? "***REDACTED***" : value)
                 << '\n';
        }
    }

    unsigned long getVersion() const {
        return version;
    }
};

int main() {
    try {
        Identity administrator{
            "platform-admin",
            {
                Permission::Read,
                Permission::Write,
                Permission::Delete
            }
        };

        Identity applicationIdentity{
            "billing-api",
            {Permission::Read}
        };

        ConfigurationStore store;

        ConfigurationResource configMap(
            "billing-config",
            "production",
            ResourceType::ConfigMap,
            {
                {"APP_PORT", "8080"},
                {"DATABASE_HOST", "postgres.internal"},
                {"DATABASE_NAME", "billing"},
                {"LOG_LEVEL", "INFO"},
                {"CACHE_ENABLED", "true"}
            }
        );

        ConfigurationResource secret(
            "billing-secret",
            "production",
            ResourceType::Secret,
            {
                {"DATABASE_USER", "billing_service"},
                {"DATABASE_PASSWORD", "Initial-Billing-Password-2026"}
            }
        );

        store.create(configMap, administrator);
        store.create(secret, administrator);

        auto loadedConfig = store.read(
            "production",
            "billing-config",
            ResourceType::ConfigMap,
            applicationIdentity
        );

        auto loadedSecret = store.read(
            "production",
            "billing-secret",
            ResourceType::Secret,
            applicationIdentity
        );

        ConfigurationPolicy policy({
            "APP_PORT",
            "DATABASE_HOST",
            "DATABASE_NAME",
            "DATABASE_PASSWORD"
        });

        ConfigurationResolver resolver(
            policy,
            {{"LOG_LEVEL", "WARNING"}}
        );

        ApplicationRuntime application("billing-api");

        auto runtimeConfiguration = resolver.resolve(
            loadedConfig,
            loadedSecret,
            {{"LOG_LEVEL", "DEBUG"}}
        );

        application.reload(runtimeConfiguration);

        application.display();

        cout << "\nCONFIGURATION PRECEDENCE\n";
        cout << "LOG_LEVEL: "
             << application.get("LOG_LEVEL") << '\n';

        cout << "\nSECRET ROTATION\n";

        // Demonstration credential. Production rotation should use
        // an external secret manager and secure random generation.
        auto rotatedSecret = store.update(
            "production",
            "billing-secret",
            {
                {"DATABASE_USER", "billing_service"},
                {"DATABASE_PASSWORD", "Rotated-Billing-Password-2026"}
            },
            administrator
        );

        auto refreshedConfiguration = resolver.resolve(
            loadedConfig,
            rotatedSecret,
            {}
        );

        application.reload(refreshedConfiguration);

        cout << "Active version: "
             << application.getVersion() << '\n';

        cout << "\nINVALID CONFIGURATION TEST\n";

        try {
            ConfigurationResource invalid(
                "invalid-config",
                "production",
                ResourceType::ConfigMap,
                {
                    {"APP_PORT", "99999"},
                    {"DATABASE_HOST", "localhost"},
                    {"DATABASE_NAME", "billing"}
                }
            );

            auto invalidCandidate = resolver.resolve(
                invalid,
                rotatedSecret,
                {}
            );

            application.reload(invalidCandidate);

        } catch (const exception& error) {
            cout << "Rejected: " << error.what() << '\n';
        }

        cout << "\nAUTHORIZATION TEST\n";

        try {
            store.update(
                "production",
                "billing-secret",
                {{"DATABASE_PASSWORD", "Unauthorized-Password"}},
                applicationIdentity
            );

        } catch (const exception& error) {
            cout << "Rejected: " << error.what() << '\n';
        }

        cout << "\nAUDIT TRAIL\n";

        for (const auto& event : store.getAudit()) {
            cout << event << '\n';
        }

        cout << "\nEXECUTION COMPLETED\n";

    } catch (const exception& error) {
        cerr << "Fatal error: " << error.what() << '\n';
        return 1;
    }

    return 0;
}
