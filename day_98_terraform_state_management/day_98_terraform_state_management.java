import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.AtomicMoveNotSupportedException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.locks.ReentrantLock;
import java.util.stream.Collectors;

/*
 * Terraform Enterprise State Governance
 *
 * Java 17 enterprise-oriented implementation.
 *
 * Features:
 * - Explicit domain types
 * - Workspace ownership
 * - State lineage and serial
 * - Backend interfaces
 * - Local durable backend
 * - Resource lifecycle
 * - State locking
 * - Optimistic concurrency
 * - Snapshot management
 * - State restoration
 * - Integrity verification
 * - Sensitive value protection
 * - Audit events
 *
 * No third-party dependencies.
 */

public class TerraformStateGovernance {

    enum ResourceStatus {
        ACTIVE,
        TAINTED,
        DEPOSED
    }

    enum OperationType {
        READ,
        APPLY,
        DESTROY,
        RESTORE
    }

    enum AccessLevel {
        READ_ONLY,
        STATE_OPERATOR,
        ADMINISTRATOR
    }

    static class StateException extends RuntimeException {
        StateException(String message) {
            super(message);
        }
    }

    static class LockException extends StateException {
        LockException(String message) {
            super(message);
        }
    }

    static class VersionConflictException extends StateException {
        VersionConflictException(String message) {
            super(message);
        }
    }

    static class IntegrityException extends StateException {
        IntegrityException(String message) {
            super(message);
        }
    }

    static class AuthorizationException extends StateException {
        AuthorizationException(String message) {
            super(message);
        }
    }

    record Actor(
        String id,
        AccessLevel accessLevel
    ) {
        Actor {
            Objects.requireNonNull(id);
            Objects.requireNonNull(accessLevel);

            if (id.isBlank()) {
                throw new IllegalArgumentException(
                    "Actor ID cannot be empty."
                );
            }
        }
    }

    record AuditEvent(
        Instant timestamp,
        String actor,
        String action,
        String workspace,
        long serial,
        String detail
    ) {}

    record StateLockRecord(
        String lockId,
        String owner,
        OperationType operation,
        Instant acquiredAt
    ) {}

    record StateSnapshot(
        String snapshotId,
        String workspace,
        String lineage,
        long serial,
        Instant createdAt,
        String checksum,
        StateDocument document
    ) {}

    record ResourceInstance(
        String address,
        String type,
        String name,
        Map<String, String> attributes,
        Set<String> sensitiveAttributes,
        ResourceStatus status
    ) {
        ResourceInstance {
            Objects.requireNonNull(address);
            Objects.requireNonNull(type);
            Objects.requireNonNull(name);
            Objects.requireNonNull(attributes);
            Objects.requireNonNull(sensitiveAttributes);
            Objects.requireNonNull(status);

            if (address.isBlank() ||
                type.isBlank() ||
                name.isBlank()) {
                throw new IllegalArgumentException(
                    "Resource identity cannot be empty."
                );
            }

            if (!attributes.keySet().containsAll(
                sensitiveAttributes
            )) {
                throw new IllegalArgumentException(
                    "Sensitive attributes must exist."
                );
            }

            attributes = Map.copyOf(attributes);
            sensitiveAttributes = Set.copyOf(sensitiveAttributes);
        }

        Map<String, String> publicAttributes() {
            Map<String, String> result =
                new LinkedHashMap<>(attributes);

            sensitiveAttributes.forEach(
                key -> result.put(key, "[REDACTED]")
            );

            return Collections.unmodifiableMap(result);
        }
    }

    record StateDocument(
        int formatVersion,
        String workspace,
        String lineage,
        long serial,
        Map<String, ResourceInstance> resources
    ) {
        StateDocument {
            resources = Map.copyOf(resources);

            if (formatVersion <= 0 ||
                serial < 0 ||
                workspace == null ||
                lineage == null) {
                throw new IntegrityException(
                    "Invalid state document."
                );
            }
        }
    }

    interface StateBackend {
        void save(StateDocument document) throws IOException;

        StateDocument load(String workspace) throws IOException;
    }

    static class FileStateBackend implements StateBackend {

        private final Path root;

        FileStateBackend(Path root) {
            this.root = root;
        }

        @Override
        public void save(StateDocument document) throws IOException {
            Path directory = root.resolve(document.workspace());

            Files.createDirectories(directory);

            Path target = directory.resolve("terraform.tfstate");

            Path temporary = Files.createTempFile(
                directory,
                "state-",
                ".tmp"
            );

            String content = serialize(document);

            try {
                Files.writeString(
                    temporary,
                    content,
                    StandardCharsets.UTF_8,
                    StandardOpenOption.TRUNCATE_EXISTING
                );

                try {
                    Files.move(
                        temporary,
                        target,
                        StandardCopyOption.ATOMIC_MOVE,
                        StandardCopyOption.REPLACE_EXISTING
                    );
                } catch (AtomicMoveNotSupportedException exception) {
                    Files.move(
                        temporary,
                        target,
                        StandardCopyOption.REPLACE_EXISTING
                    );
                }
            } finally {
                Files.deleteIfExists(temporary);
            }
        }

        @Override
        public StateDocument load(String workspace)
            throws IOException {

            Path file = root.resolve(workspace)
                .resolve("terraform.tfstate");

            if (!Files.exists(file)) {
                return null;
            }

            /*
             * The demonstration serializer is intentionally restricted.
             * It does not parse arbitrary Terraform state JSON.
             * The enterprise domain model remains independent of the
             * serialization format.
             */
            throw new IOException(
                "Loading serialized state requires a configured "
                + "Terraform-compatible state codec."
            );
        }

        private String serialize(StateDocument document) {
            StringBuilder output = new StringBuilder();

            output.append("FORMAT=")
                .append(document.formatVersion())
                .append('\n');

            output.append("WORKSPACE=")
                .append(document.workspace())
                .append('\n');

            output.append("LINEAGE=")
                .append(document.lineage())
                .append('\n');

            output.append("SERIAL=")
                .append(document.serial())
                .append('\n');

            document.resources().forEach((address, resource) -> {
                output.append("RESOURCE=")
                    .append(encode(address))
                    .append('|')
                    .append(encode(resource.type()))
                    .append('|')
                    .append(encode(resource.name()))
                    .append('|')
                    .append(resource.status())
                    .append('\n');

                resource.attributes().forEach((key, value) -> {
                    output.append("ATTRIBUTE=")
                        .append(encode(key))
                        .append('|')
                        .append(encode(value))
                        .append('|')
                        .append(resource.sensitiveAttributes()
                            .contains(key))
                        .append('\n');
                });
            });

            return output.toString();
        }

        private String encode(String value) {
            return java.util.Base64.getEncoder()
                .encodeToString(
                    value.getBytes(StandardCharsets.UTF_8)
                );
        }
    }

    static class StateLockService {

        private final ReentrantLock lock = new ReentrantLock();
        private StateLockRecord record;

        StateLockRecord acquire(
            Actor actor,
            OperationType operation
        ) {
            if (!lock.tryLock()) {
                throw new LockException(
                    "Workspace state is locked."
                );
            }

            record = new StateLockRecord(
                UUID.randomUUID().toString(),
                actor.id(),
                operation,
                Instant.now()
            );

            return record;
        }

        void release(StateLockRecord supplied) {
            if (record == null ||
                !record.lockId().equals(supplied.lockId()) ||
                !lock.isHeldByCurrentThread()) {

                throw new LockException(
                    "Invalid lock release request."
                );
            }

            record = null;
            lock.unlock();
        }

        StateLockRecord inspect() {
            return record;
        }
    }

    static class StatePolicy {

        void authorize(Actor actor, OperationType operation) {
            if (operation == OperationType.READ) {
                return;
            }

            if (actor.accessLevel() == AccessLevel.READ_ONLY) {
                throw new AuthorizationException(
                    "Read-only actors cannot modify state."
                );
            }
        }
    }

    static class StateManager {

        private final String workspace;
        private final String lineage;
        private final StateBackend backend;

        private final StateLockService lockService;
        private final StatePolicy policy;

        private final Map<String, ResourceInstance> resources =
            new LinkedHashMap<>();

        private final List<StateSnapshot> snapshots =
            new ArrayList<>();

        private final List<AuditEvent> auditEvents =
            new ArrayList<>();

        private long serial;

        StateManager(
            String workspace,
            StateBackend backend,
            StateLockService lockService,
            StatePolicy policy
        ) {
            if (workspace == null || workspace.isBlank()) {
                throw new IllegalArgumentException(
                    "Workspace name is required."
                );
            }

            this.workspace = workspace;
            this.backend = backend;
            this.lockService = lockService;
            this.policy = policy;

            this.lineage = UUID.randomUUID().toString();
            this.serial = 0;
        }

        private void validate() {
            if (serial < 0 || lineage.isBlank()) {
                throw new IntegrityException(
                    "Invalid state metadata."
                );
            }

            resources.forEach((address, resource) -> {
                if (!address.equals(resource.address())) {
                    throw new IntegrityException(
                        "Resource address mismatch."
                    );
                }
            });
        }

        private StateDocument document() {
            validate();

            return new StateDocument(
                4,
                workspace,
                lineage,
                serial,
                resources
            );
        }

        private String digest(StateDocument document) {
            try {
                MessageDigest digest =
                    MessageDigest.getInstance("SHA-256");

                String canonical = document.toString();

                return HexFormat.of().formatHex(
                    digest.digest(
                        canonical.getBytes(StandardCharsets.UTF_8)
                    )
                );
            } catch (NoSuchAlgorithmException exception) {
                throw new IllegalStateException(exception);
            }
        }

        private void audit(
            Actor actor,
            String action,
            String detail
        ) {
            auditEvents.add(new AuditEvent(
                Instant.now(),
                actor.id(),
                action,
                workspace,
                serial,
                detail
            ));
        }

        private void execute(
            Actor actor,
            OperationType operation,
            Runnable action
        ) {
            policy.authorize(actor, operation);

            StateLockRecord lock =
                lockService.acquire(actor, operation);

            try {
                action.run();
                validate();

                backend.save(document());

                audit(
                    actor,
                    operation.name(),
                    "State operation completed."
                );
            } finally {
                lockService.release(lock);
            }
        }

        void addResource(
            Actor actor,
            ResourceInstance resource
        ) {
            execute(actor, OperationType.APPLY, () -> {
                if (resources.containsKey(resource.address())) {
                    throw new StateException(
                        "Resource already exists."
                    );
                }

                resources.put(resource.address(), resource);
                serial++;
            });
        }

        void updateResource(
            Actor actor,
            String address,
            Map<String, String> attributes,
            long expectedSerial
        ) {
            execute(actor, OperationType.APPLY, () -> {
                if (serial != expectedSerial) {
                    throw new VersionConflictException(
                        "Stale state revision."
                    );
                }

                ResourceInstance previous = resources.get(address);

                if (previous == null) {
                    throw new StateException(
                        "Resource does not exist."
                    );
                }

                ResourceInstance updated = new ResourceInstance(
                    previous.address(),
                    previous.type(),
                    previous.name(),
                    attributes,
                    previous.sensitiveAttributes(),
                    previous.status()
                );

                resources.put(address, updated);
                serial++;
            });
        }

        void removeResource(Actor actor, String address) {
            execute(actor, OperationType.DESTROY, () -> {
                if (resources.remove(address) == null) {
                    throw new StateException(
                        "Resource does not exist."
                    );
                }

                serial++;
            });
        }

        StateSnapshot snapshot(Actor actor) {
            policy.authorize(actor, OperationType.READ);

            StateDocument document = document();

            StateSnapshot snapshot = new StateSnapshot(
                UUID.randomUUID().toString(),
                workspace,
                lineage,
                serial,
                Instant.now(),
                digest(document),
                document
            );

            snapshots.add(snapshot);

            audit(actor, "SNAPSHOT", snapshot.snapshotId());

            return snapshot;
        }

        void restore(
            Actor actor,
            String snapshotId
        ) {
            execute(actor, OperationType.RESTORE, () -> {
                StateSnapshot snapshot = snapshots.stream()
                    .filter(item ->
                        item.snapshotId().equals(snapshotId))
                    .findFirst()
                    .orElseThrow(() ->
                        new StateException("Snapshot not found.")
                    );

                if (!snapshot.workspace().equals(workspace) ||
                    !snapshot.lineage().equals(lineage)) {
                    throw new IntegrityException(
                        "Snapshot identity mismatch."
                    );
                }

                if (!digest(snapshot.document())
                    .equals(snapshot.checksum())) {
                    throw new IntegrityException(
                        "Snapshot checksum mismatch."
                    );
                }

                resources.clear();
                resources.putAll(snapshot.document().resources());

                // Never reuse an old serial during recovery.
                serial++;
            });
        }

        StateDocument pull(Actor actor) {
            policy.authorize(actor, OperationType.READ);
            return document();
        }

        void display() {
            System.out.println("\nWORKSPACE: " + workspace);
            System.out.println("LINEAGE: " + lineage);
            System.out.println("SERIAL: " + serial);
            System.out.println("RESOURCE COUNT: " + resources.size());

            resources.values().forEach(resource -> {
                System.out.println("\n" + resource.address());

                resource.publicAttributes().forEach(
                    (key, value) ->
                        System.out.println("  " + key + " = " + value)
                );
            });
        }

        List<AuditEvent> auditTrail() {
            return List.copyOf(auditEvents);
        }

        long serial() {
            return serial;
        }

        int resourceCount() {
            return resources.size();
        }
    }

    static class EnterpriseRepository {

        private final StateBackend backend;
        private final StatePolicy policy = new StatePolicy();

        private final Map<String, StateManager> workspaces =
            new LinkedHashMap<>();

        EnterpriseRepository(Path root) {
            backend = new FileStateBackend(root);
        }

        StateManager createWorkspace(String name) {
            if (workspaces.containsKey(name)) {
                throw new StateException(
                    "Workspace already exists."
                );
            }

            StateManager manager = new StateManager(
                name,
                backend,
                new StateLockService(),
                policy
            );

            workspaces.put(name, manager);

            return manager;
        }
    }

    public static void main(String[] args) {
        Path root = Path.of(".terraform-enterprise-lab");

        try {
            EnterpriseRepository repository =
                new EnterpriseRepository(root);

            StateManager development =
                repository.createWorkspace("development");

            StateManager production =
                repository.createWorkspace("production");

            Actor administrator = new Actor(
                "platform-admin",
                AccessLevel.ADMINISTRATOR
            );

            Actor operator = new Actor(
                "developer-01",
                AccessLevel.STATE_OPERATOR
            );

            Actor reader = new Actor(
                "auditor-01",
                AccessLevel.READ_ONLY
            );

            ResourceInstance application = new ResourceInstance(
                "aws_instance.application",
                "aws_instance",
                "application",
                Map.of(
                    "id", "i-123456",
                    "instance_type", "t3.medium",
                    "region", "ap-south-1",
                    "password", "confidential-value"
                ),
                Set.of("password"),
                ResourceStatus.ACTIVE
            );

            development.addResource(operator, application);

            StateSnapshot snapshot =
                development.snapshot(reader);

            development.updateResource(
                operator,
                "aws_instance.application",
                Map.of(
                    "id", "i-123456",
                    "instance_type", "t3.large",
                    "region", "ap-south-1",
                    "password", "updated-confidential-value"
                ),
                development.serial()
            );

            try {
                development.updateResource(
                    operator,
                    "aws_instance.application",
                    Map.of(
                        "instance_type", "t3.small",
                        "password", "confidential-value"
                    ),
                    0
                );

                throw new IllegalStateException(
                    "Stale update was not rejected."
                );
            } catch (VersionConflictException expected) {
                System.out.println(
                    "[EXPECTED] " + expected.getMessage()
                );
            }

            try {
                development.removeResource(reader,
                    "aws_instance.application");

                throw new IllegalStateException(
                    "Unauthorized operation was accepted."
                );
            } catch (AuthorizationException expected) {
                System.out.println(
                    "[EXPECTED] Read-only access enforced."
                );
            }

            development.restore(administrator, snapshot.snapshotId());

            development.display();
            production.display();

            if (production.resourceCount() != 0) {
                throw new StateException(
                    "Workspace isolation failure."
                );
            }

            if (development.serial() != 3) {
                throw new StateException(
                    "Unexpected serial number."
                );
            }

            System.out.println("\nAUDIT EVENTS");

            development.auditTrail().forEach(System.out::println);

            System.out.println(
                "\nEnterprise state governance tests passed."
            );

        } catch (Exception exception) {
            System.err.println(
                "STATE MANAGEMENT FAILURE: " + exception.getMessage()
            );

            System.exit(1);
        }
    }
}
