import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;
import java.util.Set;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.stream.Collectors;

/*
 * Ansible Fundamentals: Enterprise automation management model.
 *
 * Covers:
 * - Inventory management
 * - Inventory groups and hosts
 * - Variable precedence
 * - Playbook definitions
 * - Tasks and modules
 * - Module-specific validation
 * - Task execution and state transitions
 * - Idempotency
 * - Check mode
 * - Handlers
 * - Structured execution reports
 *
 * Runtime: Java 17
 *
 * Compile:
 * javac AnsibleFundamentals.java
 *
 * Run:
 * java AnsibleFundamentals
 * java AnsibleFundamentals --check
 * java AnsibleFundamentals --limit web01
 */

public class AnsibleFundamentals {

    enum ModuleType {
        PACKAGE,
        SERVICE,
        FILE,
        COPY,
        DEBUG
    }

    enum TaskState {
        PENDING,
        VALIDATED,
        CHANGED,
        OK,
        FAILED,
        SKIPPED
    }

    enum ExecutionMode {
        NORMAL,
        CHECK
    }

    static class AutomationException extends RuntimeException {
        AutomationException(String message) {
            super(message);
        }

        AutomationException(String message, Throwable cause) {
            super(message, cause);
        }
    }

    record Host(
        String name,
        String address,
        String user,
        int port,
        Map<String, String> variables
    ) {
        Host {
            if (name == null || name.isBlank()) {
                throw new AutomationException("Host name is required");
            }

            if (address == null || address.isBlank()) {
                throw new AutomationException("Host address is required");
            }

            if (user == null || user.isBlank()) {
                throw new AutomationException("SSH user is required");
            }

            if (port < 1 || port > 65535) {
                throw new AutomationException("Invalid SSH port");
            }

            variables = Map.copyOf(
                Objects.requireNonNull(variables)
            );
        }
    }

    record TaskDefinition(
        String name,
        ModuleType module,
        Map<String, String> arguments,
        List<String> notifications
    ) {
        TaskDefinition {
            if (name == null || name.isBlank()) {
                throw new AutomationException(
                    "Task name cannot be empty"
                );
            }

            Objects.requireNonNull(module);
            arguments = Map.copyOf(arguments);
            notifications = List.copyOf(notifications);
        }
    }

    record TaskResult(
        String host,
        String task,
        TaskState state,
        String message
    ) {}

    record Playbook(
        String name,
        String targetGroup,
        Map<String, String> variables,
        List<TaskDefinition> tasks,
        List<TaskDefinition> handlers
    ) {
        Playbook {
            if (name == null || name.isBlank()) {
                throw new AutomationException(
                    "Playbook name is required"
                );
            }

            if (targetGroup == null || targetGroup.isBlank()) {
                throw new AutomationException(
                    "Target inventory group is required"
                );
            }

            variables = Map.copyOf(variables);
            tasks = List.copyOf(tasks);
            handlers = List.copyOf(handlers);
        }
    }

    static final class Inventory {
        private final Map<String, List<Host>> groups =
            new LinkedHashMap<>();

        private final Set<String> registeredHosts =
            new HashSet<>();

        void addGroup(String name, List<Host> hosts) {
            if (name == null || name.isBlank() || hosts.isEmpty()) {
                throw new AutomationException(
                    "Inventory group requires a name and hosts"
                );
            }

            if (groups.containsKey(name)) {
                throw new AutomationException(
                    "Duplicate group: " + name
                );
            }

            for (Host host : hosts) {
                if (!registeredHosts.add(host.name())) {
                    throw new AutomationException(
                        "Duplicate inventory host: " + host.name()
                    );
                }
            }

            groups.put(name, List.copyOf(hosts));
        }

        List<Host> getHosts(String group) {
            List<Host> hosts = groups.get(group);

            if (hosts == null) {
                throw new AutomationException(
                    "Unknown inventory group: " + group
                );
            }

            return hosts;
        }

        List<String> groupNames() {
            return List.copyOf(groups.keySet());
        }
    }

    static final class VariableResolver {
        private static final Pattern VARIABLE_PATTERN =
            Pattern.compile("\\{\\{\\s*([a-zA-Z_][a-zA-Z0-9_]*)\\s*}}");

        /*
         * Precedence represented here:
         * group variables < host variables < play variables < extra variables.
         *
         * Ansible supports more variable sources than this demonstration.
         */
        static Map<String, String> resolve(
            Map<String, String> groupVars,
            Map<String, String> hostVars,
            Map<String, String> playVars,
            Map<String, String> extraVars
        ) {
            Map<String, String> resolved = new LinkedHashMap<>();

            resolved.putAll(groupVars);
            resolved.putAll(hostVars);
            resolved.putAll(playVars);
            resolved.putAll(extraVars);

            return Collections.unmodifiableMap(resolved);
        }

        static String render(
            String input,
            Map<String, String> variables
        ) {
            Matcher matcher = VARIABLE_PATTERN.matcher(input);
            StringBuffer output = new StringBuffer();

            while (matcher.find()) {
                String variable = matcher.group(1);

                if (!variables.containsKey(variable)) {
                    throw new AutomationException(
                        "Undefined variable: " + variable
                    );
                }

                matcher.appendReplacement(
                    output,
                    Matcher.quoteReplacement(
                        variables.get(variable)
                    )
                );
            }

            matcher.appendTail(output);
            return output.toString();
        }
    }

    interface ModuleExecutor {
        boolean execute(
            Host host,
            Map<String, String> arguments,
            Map<String, String> machineState,
            ExecutionMode mode
        );
    }

    static final class ModuleRegistry {
        private final Map<ModuleType, ModuleExecutor> executors =
            new HashMap<>();

        ModuleRegistry() {
            executors.put(
                ModuleType.PACKAGE,
                this::executePackage
            );

            executors.put(
                ModuleType.SERVICE,
                this::executeService
            );

            executors.put(
                ModuleType.FILE,
                this::executeFile
            );

            executors.put(
                ModuleType.COPY,
                this::executeCopy
            );

            executors.put(
                ModuleType.DEBUG,
                this::executeDebug
            );
        }

        boolean execute(
            ModuleType module,
            Host host,
            Map<String, String> arguments,
            Map<String, String> machineState,
            ExecutionMode mode
        ) {
            ModuleExecutor executor = executors.get(module);

            if (executor == null) {
                throw new AutomationException(
                    "No executor registered for " + module
                );
            }

            return executor.execute(
                host,
                arguments,
                machineState,
                mode
            );
        }

        private boolean executePackage(
            Host host,
            Map<String, String> args,
            Map<String, String> state,
            ExecutionMode mode
        ) {
            String name = required(args, "name");
            String desired = required(args, "state");

            if (!Set.of("present", "absent").contains(desired)) {
                throw new AutomationException(
                    "Invalid package state: " + desired
                );
            }

            String key = host.name() + ":package:" + name;
            String current = state.getOrDefault(key, "absent");

            String target = desired.equals("present")
                ? "installed"
                : "absent";

            boolean changed = !current.equals(target);

            if (changed && mode == ExecutionMode.NORMAL) {
                state.put(key, target);
            }

            return changed;
        }

        private boolean executeService(
            Host host,
            Map<String, String> args,
            Map<String, String> state,
            ExecutionMode mode
        ) {
            String name = required(args, "name");
            String desired = required(args, "state");

            if (!Set.of("started", "stopped").contains(desired)) {
                throw new AutomationException(
                    "Invalid service state: " + desired
                );
            }

            String key = host.name() + ":service:" + name;
            String current = state.getOrDefault(key, "stopped");

            boolean changed = !current.equals(desired);

            if (changed && mode == ExecutionMode.NORMAL) {
                state.put(key, desired);
            }

            return changed;
        }

        private boolean executeFile(
            Host host,
            Map<String, String> args,
            Map<String, String> state,
            ExecutionMode mode
        ) {
            String filePath = required(args, "path");
            String desired = required(args, "state");

            if (!filePath.startsWith("/")) {
                throw new AutomationException(
                    "File path must be absolute"
                );
            }

            if (!Set.of("directory", "file", "absent").contains(desired)) {
                throw new AutomationException(
                    "Invalid file state"
                );
            }

            String key = host.name() + ":file:" + filePath;

            String target = desired + ":" +
                args.getOrDefault("mode", "0644");

            String current = state.getOrDefault(key, "absent");
            boolean changed = !current.equals(target);

            if (changed && mode == ExecutionMode.NORMAL) {
                state.put(key, target);
            }

            return changed;
        }

        private boolean executeCopy(
            Host host,
            Map<String, String> args,
            Map<String, String> state,
            ExecutionMode mode
        ) {
            String destination = required(args, "dest");
            String content = args.getOrDefault("content", "");

            if (!destination.startsWith("/")) {
                throw new AutomationException(
                    "Copy destination must be absolute"
                );
            }

            String key = host.name() + ":copy:" + destination;
            String current = state.getOrDefault(key, "");

            boolean changed = !current.equals(content);

            if (changed && mode == ExecutionMode.NORMAL) {
                state.put(key, content);
            }

            return changed;
        }

        private boolean executeDebug(
            Host host,
            Map<String, String> args,
            Map<String, String> state,
            ExecutionMode mode
        ) {
            System.out.println(
                "[DEBUG] " + host.name() + ": " +
                args.getOrDefault("msg", "Debug task executed")
            );

            return false;
        }

        private static String required(
            Map<String, String> args,
            String key
        ) {
            String value = args.get(key);

            if (value == null || value.isBlank()) {
                throw new AutomationException(
                    "Required module argument missing: " + key
                );
            }

            return value;
        }
    }

    static final class AutomationService {
        private final Inventory inventory;
        private final Playbook playbook;
        private final ModuleRegistry registry;
        private final ExecutionMode mode;

        private final Map<String, String> groupVariables;
        private final Map<String, String> extraVariables;

        private final Map<String, String> machineState =
            new HashMap<>();

        private final List<TaskResult> results =
            new ArrayList<>();

        AutomationService(
            Inventory inventory,
            Playbook playbook,
            Map<String, String> groupVariables,
            Map<String, String> extraVariables,
            ExecutionMode mode
        ) {
            this.inventory = inventory;
            this.playbook = playbook;
            this.groupVariables = Map.copyOf(groupVariables);
            this.extraVariables = Map.copyOf(extraVariables);
            this.mode = mode;
            this.registry = new ModuleRegistry();

            validatePlaybook();
        }

        private void validatePlaybook() {
            inventory.getHosts(playbook.targetGroup());

            if (playbook.tasks().isEmpty()) {
                throw new AutomationException(
                    "Playbook must contain tasks"
                );
            }

            Set<String> handlerNames = new HashSet<>();

            for (TaskDefinition handler : playbook.handlers()) {
                validateTask(handler);

                if (!handlerNames.add(handler.name())) {
                    throw new AutomationException(
                        "Duplicate handler: " + handler.name()
                    );
                }
            }

            for (TaskDefinition task : playbook.tasks()) {
                validateTask(task);

                for (String notification : task.notifications()) {
                    if (!handlerNames.contains(notification)) {
                        throw new AutomationException(
                            "Unknown handler: " + notification
                        );
                    }
                }
            }
        }

        private void validateTask(TaskDefinition task) {
            switch (task.module()) {
                case PACKAGE -> {
                    required(task.arguments(), "name");
                    required(task.arguments(), "state");
                }
                case SERVICE -> {
                    required(task.arguments(), "name");
                    required(task.arguments(), "state");
                }
                case FILE -> {
                    required(task.arguments(), "path");
                    required(task.arguments(), "state");
                }
                case COPY -> {
                    required(task.arguments(), "dest");
                    if (!task.arguments().containsKey("content")) {
                        throw new AutomationException(
                            "Copy content is required"
                        );
                    }
                }
                case DEBUG -> {
                    // Debug accepts an optional message.
                }
            }
        }

        private static String required(
            Map<String, String> arguments,
            String name
        ) {
            String value = arguments.get(name);

            if (value == null || value.isBlank()) {
                throw new AutomationException(
                    "Missing argument: " + name
                );
            }

            return value;
        }

        private Map<String, String> variablesFor(Host host) {
            return VariableResolver.resolve(
                groupVariables,
                host.variables(),
                playbook.variables(),
                extraVariables
            );
        }

        private TaskResult executeTask(
            Host host,
            TaskDefinition task
        ) {
            Map<String, String> variables = variablesFor(host);

            Map<String, String> arguments = task.arguments()
                .entrySet()
                .stream()
                .collect(Collectors.toMap(
                    Map.Entry::getKey,
                    entry -> VariableResolver.render(
                        entry.getValue(),
                        variables
                    ),
                    (first, second) -> second,
                    LinkedHashMap::new
                ));

            try {
                boolean changed = registry.execute(
                    task.module(),
                    host,
                    arguments,
                    machineState,
                    mode
                );

                TaskResult result = new TaskResult(
                    host.name(),
                    task.name(),
                    changed ? TaskState.CHANGED : TaskState.OK,
                    "Module " + task.module() + " evaluated"
                );

                results.add(result);

                System.out.printf(
                    "[%s] %s | %s%n",
                    result.state(),
                    result.host(),
                    result.task()
                );

                return result;

            } catch (RuntimeException exception) {
                TaskResult failed = new TaskResult(
                    host.name(),
                    task.name(),
                    TaskState.FAILED,
                    exception.getMessage()
                );

                results.add(failed);

                throw new AutomationException(
                    "Task failed on " + host.name() +
                    ": " + task.name(),
                    exception
                );
            }
        }

        List<TaskResult> execute(Optional<String> limit) {
            List<Host> hosts = inventory.getHosts(
                playbook.targetGroup()
            );

            if (limit.isPresent()) {
                String hostname = limit.get();

                hosts = hosts.stream()
                    .filter(host -> host.name().equals(hostname))
                    .toList();

                if (hosts.isEmpty()) {
                    throw new AutomationException(
                        "Host is not in target group: " + hostname
                    );
                }
            }

            Map<String, Host> hostIndex = hosts.stream()
                .collect(Collectors.toMap(
                    Host::name,
                    host -> host
                ));

            Map<String, TaskDefinition> handlerIndex =
                playbook.handlers().stream()
                    .collect(Collectors.toMap(
                        TaskDefinition::name,
                        handler -> handler
                    ));

            Set<String> notifications = new HashSet<>();

            for (Host host : hosts) {
                for (TaskDefinition task : playbook.tasks()) {
                    TaskResult result = executeTask(host, task);

                    if (result.state() == TaskState.CHANGED) {
                        for (String handler : task.notifications()) {
                            notifications.add(
                                host.name() + ":" + handler
                            );
                        }
                    }
                }
            }

            /*
             * Handlers execute once per host and handler name,
             * even when several tasks notify the same handler.
             */
            for (String notification : notifications) {
                String[] parts = notification.split(":", 2);

                Host host = hostIndex.get(parts[0]);
                TaskDefinition handler = handlerIndex.get(parts[1]);

                if (host == null || handler == null) {
                    throw new AutomationException(
                        "Handler resolution failed"
                    );
                }

                executeTask(host, handler);
            }

            return List.copyOf(results);
        }

        void printReport() {
            Map<TaskState, Long> counts = results.stream()
                .collect(Collectors.groupingBy(
                    TaskResult::state,
                    Collectors.counting()
                ));

            System.out.println("\nAutomation report");
            System.out.println("-----------------");

            for (TaskState state : TaskState.values()) {
                System.out.printf(
                    "%-10s %d%n",
                    state,
                    counts.getOrDefault(state, 0L)
                );
            }

            System.out.println("Mode: " + mode);
        }
    }

    static Inventory buildInventory() {
        Inventory inventory = new Inventory();

        inventory.addGroup(
            "webservers",
            List.of(
                new Host(
                    "web01",
                    "192.0.2.10",
                    "automation",
                    22,
                    Map.of("server_role", "primary")
                ),
                new Host(
                    "web02",
                    "192.0.2.11",
                    "automation",
                    22,
                    Map.of("server_role", "secondary")
                )
            )
        );

        inventory.addGroup(
            "database",
            List.of(
                new Host(
                    "db01",
                    "192.0.2.20",
                    "automation",
                    22,
                    Map.of("server_role", "database")
                )
            )
        );

        return inventory;
    }

    static Playbook buildPlaybook() {
        List<TaskDefinition> tasks = List.of(
            new TaskDefinition(
                "Install Nginx",
                ModuleType.PACKAGE,
                Map.of(
                    "name", "{{ web_package }}",
                    "state", "present"
                ),
                List.of("Restart Nginx")
            ),
            new TaskDefinition(
                "Start Nginx",
                ModuleType.SERVICE,
                Map.of(
                    "name", "{{ web_service }}",
                    "state", "started"
                ),
                List.of()
            ),
            new TaskDefinition(
                "Create application directory",
                ModuleType.FILE,
                Map.of(
                    "path", "{{ application_directory }}",
                    "state", "directory",
                    "mode", "0755"
                ),
                List.of()
            ),
            new TaskDefinition(
                "Deploy application configuration",
                ModuleType.COPY,
                Map.of(
                    "dest",
                    "/opt/ansible-demo/application.conf",
                    "content",
                    "environment={{ deployment_environment }};role={{ server_role }}"
                ),
                List.of()
            ),
            new TaskDefinition(
                "Display host details",
                ModuleType.DEBUG,
                Map.of(
                    "msg",
                    "Configured {{ server_role }} host"
                ),
                List.of()
            )
        );

        List<TaskDefinition> handlers = List.of(
            new TaskDefinition(
                "Restart Nginx",
                ModuleType.SERVICE,
                Map.of(
                    "name", "nginx",
                    "state", "started"
                ),
                List.of()
            )
        );

        return new Playbook(
            "Configure web infrastructure",
            "webservers",
            Map.of(
                "web_package", "nginx",
                "web_service", "nginx",
                "application_directory", "/opt/ansible-demo",
                "deployment_environment", "production"
            ),
            tasks,
            handlers
        );
    }

    public static void main(String[] args) {
        try {
            boolean checkMode = false;
            Optional<String> limit = Optional.empty();

            for (int i = 0; i < args.length; i++) {
                switch (args[i]) {
                    case "--check" -> checkMode = true;

                    case "--limit" -> {
                        if (i + 1 >= args.length) {
                            throw new AutomationException(
                                "--limit requires a hostname"
                            );
                        }

                        limit = Optional.of(args[++i]);
                    }

                    default -> throw new AutomationException(
                        "Unknown argument: " + args[i]
                    );
                }
            }

            Inventory inventory = buildInventory();
            Playbook playbook = buildPlaybook();

            AutomationService service = new AutomationService(
                inventory,
                playbook,
                Map.of("deployment_environment", "development"),
                Map.of(),
                checkMode
                    ? ExecutionMode.CHECK
                    : ExecutionMode.NORMAL
            );

            System.out.println("Ansible Fundamentals");
            System.out.println("Inventory groups: " +
                inventory.groupNames());

            System.out.println("Playbook: " + playbook.name());
            System.out.println("Target: " + playbook.targetGroup());
            System.out.println();

            List<TaskResult> results = service.execute(limit);

            service.printReport();

            if (results.stream().anyMatch(
                result -> result.state() == TaskState.FAILED
            )) {
                System.exit(1);
            }

        } catch (AutomationException exception) {
            System.err.println(
                "AUTOMATION ERROR: " + exception.getMessage()
            );
            System.exit(1);

        } catch (Exception exception) {
            System.err.println(
                "UNEXPECTED ERROR: " + exception.getMessage()
            );
            System.exit(2);
        }
    }
}
