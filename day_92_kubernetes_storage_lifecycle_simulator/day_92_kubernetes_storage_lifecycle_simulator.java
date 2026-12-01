import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.EnumSet;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.stream.Collectors;

/**
 * Enterprise Kubernetes Storage Governance Model.
 *
 * Java 17
 *
 * Models StorageClasses, PVs, PVCs, StatefulSets, dynamic
 * provisioning, binding, expansion, reclaim policies,
 * reconciliation, and enterprise policy validation.
 */
public class KubernetesStorageEnterprise {

    enum AccessMode {
        READ_WRITE_ONCE,
        READ_ONLY_MANY,
        READ_WRITE_MANY,
        READ_WRITE_ONCE_POD
    }

    enum VolumePhase {
        AVAILABLE,
        BOUND,
        RELEASED,
        FAILED
    }

    enum ClaimPhase {
        PENDING,
        BOUND,
        LOST
    }

    enum ReclaimPolicy {
        RETAIN,
        DELETE
    }

    enum BindingMode {
        IMMEDIATE,
        WAIT_FOR_FIRST_CONSUMER
    }

    enum StatefulSetPhase {
        PENDING,
        RUNNING,
        FAILED
    }

    static class StorageException extends RuntimeException {
        StorageException(String message) {
            super(message);
        }
    }

    static class ValidationException extends StorageException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class ProvisioningException extends StorageException {
        ProvisioningException(String message) {
            super(message);
        }
    }

    record StorageEvent(
        String type,
        String resource,
        Instant timestamp
    ) {}

    record StoragePolicy(
        String name,
        String provisioner,
        ReclaimPolicy reclaimPolicy,
        BindingMode bindingMode,
        boolean allowExpansion,
        Map<String, String> parameters
    ) {
        StoragePolicy {
            validateName(name);

            if (provisioner == null || provisioner.isBlank()) {
                throw new ValidationException("Provisioner is required.");
            }

            Objects.requireNonNull(reclaimPolicy);
            Objects.requireNonNull(bindingMode);

            parameters = Map.copyOf(parameters);
        }
    }

    static final class PersistentVolume {

        private final String name;
        private final String volumeId;
        private final String storageClass;
        private final Set<AccessMode> accessModes;
        private final ReclaimPolicy reclaimPolicy;

        private int capacityGi;
        private VolumePhase phase;
        private String claimReference;

        PersistentVolume(
            String name,
            int capacityGi,
            Set<AccessMode> accessModes,
            String storageClass,
            ReclaimPolicy reclaimPolicy
        ) {
            validateName(name);
            validateCapacity(capacityGi);
            validateName(storageClass);

            if (accessModes == null || accessModes.isEmpty()) {
                throw new ValidationException("Access modes required.");
            }

            this.name = name;
            this.volumeId = UUID.randomUUID().toString();
            this.capacityGi = capacityGi;
            this.accessModes = Set.copyOf(accessModes);
            this.storageClass = storageClass;
            this.reclaimPolicy = reclaimPolicy;
            this.phase = VolumePhase.AVAILABLE;
        }

        String name() {
            return name;
        }

        int capacityGi() {
            return capacityGi;
        }

        Set<AccessMode> accessModes() {
            return accessModes;
        }

        String storageClass() {
            return storageClass;
        }

        ReclaimPolicy reclaimPolicy() {
            return reclaimPolicy;
        }

        VolumePhase phase() {
            return phase;
        }

        String claimReference() {
            return claimReference;
        }

        void bind(String claimKey) {
            phase = VolumePhase.BOUND;
            claimReference = claimKey;
        }

        void release() {
            phase = VolumePhase.RELEASED;
            claimReference = null;
        }

        void expand(int capacity) {
            capacityGi = capacity;
        }
    }

    static final class PersistentVolumeClaim {

        private final String name;
        private final String namespace;
        private final Set<AccessMode> accessModes;
        private final String storageClass;

        private int requestedGi;
        private ClaimPhase phase = ClaimPhase.PENDING;
        private String volumeName;

        PersistentVolumeClaim(
            String name,
            String namespace,
            int requestedGi,
            Set<AccessMode> accessModes,
            String storageClass
        ) {
            validateName(name);
            validateName(namespace);
            validateCapacity(requestedGi);

            if (accessModes == null || accessModes.isEmpty()) {
                throw new ValidationException("Access modes required.");
            }

            this.name = name;
            this.namespace = namespace;
            this.requestedGi = requestedGi;
            this.accessModes = Set.copyOf(accessModes);
            this.storageClass = storageClass;
        }

        String key() {
            return namespace + "/" + name;
        }

        String storageClass() {
            return storageClass;
        }

        int requestedGi() {
            return requestedGi;
        }

        ClaimPhase phase() {
            return phase;
        }

        String volumeName() {
            return volumeName;
        }

        Set<AccessMode> accessModes() {
            return accessModes;
        }

        void bind(String volumeName) {
            this.volumeName = volumeName;
            this.phase = ClaimPhase.BOUND;
        }

        void expand(int newCapacity) {
            requestedGi = newCapacity;
        }
    }

    static final class StatefulSet {

        private final String name;
        private final String namespace;
        private final int replicas;
        private final List<String> claimNames = new ArrayList<>();

        private int readyReplicas;
        private StatefulSetPhase phase = StatefulSetPhase.PENDING;

        StatefulSet(String name, String namespace, int replicas) {
            validateName(name);
            validateName(namespace);

            if (replicas < 0 || replicas > 1000) {
                throw new ValidationException("Invalid replica count.");
            }

            this.name = name;
            this.namespace = namespace;
            this.replicas = replicas;
        }

        String key() {
            return namespace + "/" + name;
        }

        void addClaim(String claimName) {
            claimNames.add(claimName);
        }

        void incrementReady() {
            readyReplicas++;
        }

        void setPhase(StatefulSetPhase phase) {
            this.phase = phase;
        }

        int readyReplicas() {
            return readyReplicas;
        }

        int replicas() {
            return replicas;
        }

        StatefulSetPhase phase() {
            return phase;
        }

        List<String> claimNames() {
            return List.copyOf(claimNames);
        }
    }

    static void validateName(String name) {
        if (
            name == null ||
            !name.matches("[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?")
        ) {
            throw new ValidationException("Invalid resource name: " + name);
        }
    }

    static void validateCapacity(int capacity) {
        if (capacity <= 0) {
            throw new ValidationException("Capacity must be positive.");
        }
    }

    interface StorageProvisioner {
        PersistentVolume provision(
            PersistentVolumeClaim claim,
            StoragePolicy policy
        );
    }

    static final class DynamicProvisioner implements StorageProvisioner {

        @Override
        public PersistentVolume provision(
            PersistentVolumeClaim claim,
            StoragePolicy policy
        ) {
            if (
                policy.provisioner().equals(
                    "kubernetes.io/no-provisioner"
                )
            ) {
                throw new ProvisioningException(
                    "Manual provisioning is required."
                );
            }

            return new PersistentVolume(
                "dynamic-" + UUID.randomUUID().toString().substring(0, 12),
                claim.requestedGi(),
                claim.accessModes(),
                policy.name(),
                policy.reclaimPolicy()
            );
        }
    }

    static final class StorageService {

        private final Map<String, StoragePolicy> policies =
            new HashMap<>();

        private final Map<String, PersistentVolume> volumes =
            new HashMap<>();

        private final Map<String, PersistentVolumeClaim> claims =
            new HashMap<>();

        private final Map<String, StatefulSet> statefulSets =
            new HashMap<>();

        private final List<StorageEvent> events =
            new ArrayList<>();

        private final StorageProvisioner provisioner;

        StorageService(StorageProvisioner provisioner) {
            this.provisioner = provisioner;
        }

        private void event(String type, String resource) {
            events.add(new StorageEvent(
                type,
                resource,
                Instant.now()
            ));
        }

        void addStoragePolicy(StoragePolicy policy) {
            if (policies.putIfAbsent(policy.name(), policy) != null) {
                throw new ValidationException(
                    "StorageClass already exists."
                );
            }

            event("StorageClassCreated", policy.name());
        }

        void registerVolume(PersistentVolume volume) {
            if (!policies.containsKey(volume.storageClass())) {
                throw new ValidationException("Unknown StorageClass.");
            }

            if (volumes.putIfAbsent(volume.name(), volume) != null) {
                throw new ValidationException("Duplicate PV.");
            }

            event("PersistentVolumeCreated", volume.name());
        }

        private boolean compatible(
            PersistentVolume volume,
            PersistentVolumeClaim claim
        ) {
            return volume.phase() == VolumePhase.AVAILABLE
                && volume.capacityGi() >= claim.requestedGi()
                && volume.storageClass().equals(claim.storageClass())
                && volume.accessModes().containsAll(claim.accessModes());
        }

        void createClaim(PersistentVolumeClaim claim) {
            if (
                claim.storageClass() != null &&
                !policies.containsKey(claim.storageClass())
            ) {
                throw new ValidationException("Unknown StorageClass.");
            }

            if (claims.putIfAbsent(claim.key(), claim) != null) {
                throw new ValidationException("Duplicate PVC.");
            }

            event("PersistentVolumeClaimCreated", claim.key());

            if (claim.storageClass() == null) {
                return;
            }

            StoragePolicy policy = policies.get(claim.storageClass());

            if (policy.bindingMode() == BindingMode.IMMEDIATE) {
                reconcile(claim.key());
            }
        }

        void reconcile(String key) {
            PersistentVolumeClaim claim = claims.get(key);

            if (claim == null) {
                throw new StorageException("PVC not found.");
            }

            if (claim.phase() != ClaimPhase.PENDING) {
                return;
            }

            List<PersistentVolume> candidates = volumes.values()
                .stream()
                .filter(volume -> compatible(volume, claim))
                .sorted(
                    Comparator.comparingInt(PersistentVolume::capacityGi)
                        .thenComparing(PersistentVolume::name)
                )
                .toList();

            if (!candidates.isEmpty()) {
                bind(claim, candidates.get(0));
                return;
            }

            if (claim.storageClass() == null) {
                event("ClaimPending", key);
                return;
            }

            StoragePolicy policy = policies.get(claim.storageClass());

            if (
                policy.bindingMode() ==
                BindingMode.WAIT_FOR_FIRST_CONSUMER
            ) {
                event("ProvisioningDeferred", key);
                return;
            }

            PersistentVolume volume = provisioner.provision(
                claim,
                policy
            );

            registerVolume(volume);
            bind(claim, volume);
        }

        private void bind(
            PersistentVolumeClaim claim,
            PersistentVolume volume
        ) {
            if (!compatible(volume, claim)) {
                throw new StorageException("PV/PVC compatibility failure.");
            }

            volume.bind(claim.key());
            claim.bind(volume.name());

            event("VolumeBound", claim.key());
        }

        void scheduleClaim(String key) {
            reconcile(key);
        }

        void expandClaim(String key, int newCapacityGi) {
            validateCapacity(newCapacityGi);

            PersistentVolumeClaim claim = claims.get(key);

            if (claim == null || claim.phase() != ClaimPhase.BOUND) {
                throw new StorageException(
                    "Claim must be bound before expansion."
                );
            }

            if (newCapacityGi <= claim.requestedGi()) {
                throw new ValidationException(
                    "Expansion must increase capacity."
                );
            }

            StoragePolicy policy = policies.get(claim.storageClass());

            if (!policy.allowExpansion()) {
                throw new StorageException("Expansion not permitted.");
            }

            PersistentVolume volume = volumes.get(claim.volumeName());

            if (volume == null) {
                throw new StorageException("Backing volume is missing.");
            }

            volume.expand(newCapacityGi);
            claim.expand(newCapacityGi);

            event("VolumeExpanded", key);
        }

        void deleteClaim(String key) {
            PersistentVolumeClaim claim = claims.get(key);

            if (claim == null) {
                throw new StorageException("PVC not found.");
            }

            if (claim.phase() == ClaimPhase.BOUND) {
                PersistentVolume volume = volumes.get(claim.volumeName());

                if (volume != null) {
                    if (volume.reclaimPolicy() == ReclaimPolicy.DELETE) {
                        volumes.remove(volume.name());
                        event("VolumeDeleted", volume.name());
                    } else {
                        volume.release();
                        event("VolumeRetained", volume.name());
                    }
                }
            }

            claims.remove(key);
            event("ClaimDeleted", key);
        }

        StatefulSet createStatefulSet(
            String name,
            String namespace,
            int replicas,
            int requestedGi,
            String storageClass
        ) {
            StatefulSet statefulSet =
                new StatefulSet(name, namespace, replicas);

            if (statefulSets.containsKey(statefulSet.key())) {
                throw new ValidationException(
                    "StatefulSet already exists."
                );
            }

            statefulSets.put(statefulSet.key(), statefulSet);

            try {
                for (int ordinal = 0; ordinal < replicas; ordinal++) {
                    PersistentVolumeClaim claim =
                        new PersistentVolumeClaim(
                            name + "-" + ordinal,
                            namespace,
                            requestedGi,
                            EnumSet.of(AccessMode.READ_WRITE_ONCE),
                            storageClass
                        );

                    createClaim(claim);
                    scheduleClaim(claim.key());

                    statefulSet.addClaim(claim.key());

                    if (claim.phase() != ClaimPhase.BOUND) {
                        statefulSet.setPhase(StatefulSetPhase.PENDING);
                        return statefulSet;
                    }

                    statefulSet.incrementReady();
                }

                statefulSet.setPhase(StatefulSetPhase.RUNNING);

                event("StatefulSetReady", statefulSet.key());

                return statefulSet;

            } catch (StorageException exception) {
                statefulSet.setPhase(StatefulSetPhase.FAILED);
                throw exception;
            }
        }

        void deleteStatefulSet(String key) {
            StatefulSet statefulSet = statefulSets.remove(key);

            if (statefulSet == null) {
                throw new StorageException("StatefulSet not found.");
            }

            // The PVC retention lifecycle is independent of StatefulSet deletion.
            event("StatefulSetDeleted", key);
        }

        Map<String, Object> report() {
            Map<String, Object> report = new HashMap<>();

            report.put("storageClasses", policies.keySet());

            report.put(
                "volumes",
                volumes.values().stream()
                    .map(volume -> Map.of(
                        "name", volume.name(),
                        "capacityGi", volume.capacityGi(),
                        "phase", volume.phase().name()
                    ))
                    .toList()
            );

            report.put(
                "claims",
                claims.values().stream()
                    .map(claim -> Map.of(
                        "name", claim.key(),
                        "phase", claim.phase().name(),
                        "volume", claim.volumeName() == null
                            ? "unbound"
                            : claim.volumeName()
                    ))
                    .toList()
            );

            report.put(
                "statefulSets",
                statefulSets.values().stream()
                    .map(set -> Map.of(
                        "name", set.key(),
                        "phase", set.phase().name(),
                        "replicas", set.replicas(),
                        "readyReplicas", set.readyReplicas()
                    ))
                    .toList()
            );

            report.put("eventCount", events.size());

            return report;
        }
    }

    public static void main(String[] args) {
        StorageService service = new StorageService(
            new DynamicProvisioner()
        );

        try {
            service.addStoragePolicy(new StoragePolicy(
                "production-ssd",
                "example.csi.storage.k8s.io",
                ReclaimPolicy.DELETE,
                BindingMode.IMMEDIATE,
                true,
                Map.of(
                    "type", "ssd",
                    "encrypted", "true"
                )
            ));

            service.addStoragePolicy(new StoragePolicy(
                "backup-retained",
                "example.csi.storage.k8s.io",
                ReclaimPolicy.RETAIN,
                BindingMode.WAIT_FOR_FIRST_CONSUMER,
                true,
                Map.of("type", "standard")
            ));

            service.registerVolume(new PersistentVolume(
                "manual-pv-01",
                200,
                EnumSet.of(AccessMode.READ_WRITE_ONCE),
                "production-ssd",
                ReclaimPolicy.RETAIN
            ));

            service.createClaim(new PersistentVolumeClaim(
                "backup",
                "production",
                100,
                EnumSet.of(AccessMode.READ_WRITE_ONCE),
                "production-ssd"
            ));

            StatefulSet postgres = service.createStatefulSet(
                "postgres",
                "production",
                3,
                50,
                "production-ssd"
            );

            if (postgres.phase() != StatefulSetPhase.RUNNING) {
                throw new StorageException(
                    "Database StatefulSet is not ready."
                );
            }

            service.expandClaim(
                "production/postgres-0",
                100
            );

            service.deleteStatefulSet("production/postgres");

            if (!service.report().containsKey("claims")) {
                throw new StorageException("Storage integrity failure.");
            }

            service.deleteClaim("production/backup");

            System.out.println("\nENTERPRISE STORAGE REPORT");

            service.report().forEach(
                (key, value) -> System.out.println(key + ": " + value)
            );

            try {
                validateCapacity(-10);
            } catch (ValidationException expected) {
                System.out.println(
                    "\nExpected validation failure: " +
                    expected.getMessage()
                );
            }

        } catch (StorageException exception) {
            System.err.println(
                "Storage service failure: " + exception.getMessage()
            );

            System.exit(1);
        }
    }
}
