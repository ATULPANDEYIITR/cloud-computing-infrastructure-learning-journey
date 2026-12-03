import java.util.*;
import java.util.stream.Collectors;

/*
 * Kubernetes Enterprise Scaling and Resource Governance
 *
 * Java 17
 * Standard library only.
 *
 * Domain services:
 * - Horizontal Pod Autoscaler
 * - Vertical Pod Autoscaler
 * - Cluster Autoscaler
 * - Resource admission validation
 * - Pod scheduling
 * - Resource-limit enforcement
 * - Scaling event management
 * - Capacity reporting
 */

public class KubernetesScaling {

    enum PodState {
        PENDING,
        RUNNING,
        UNSCHEDULABLE,
        OOM_KILLED
    }

    enum ScalingAction {
        SCALE_UP,
        SCALE_DOWN,
        NO_CHANGE
    }

    static class ScalingException extends RuntimeException {
        ScalingException(String message) {
            super(message);
        }
    }

    record Resource(int cpu, int memory) {

        Resource {
            if (cpu < 0 || memory < 0) {
                throw new ScalingException(
                    "Resource quantities cannot be negative"
                );
            }
        }

        boolean fitsWithin(Resource other) {
            return cpu <= other.cpu && memory <= other.memory;
        }

        Resource plus(Resource other) {
            return new Resource(
                cpu + other.cpu,
                memory + other.memory
            );
        }
    }

    record ResourcePolicy(
        Resource requests,
        Resource limits
    ) {
        ResourcePolicy {
            Objects.requireNonNull(requests);
            Objects.requireNonNull(limits);

            if (requests.cpu() == 0 ||
                requests.memory() == 0 ||
                !requests.fitsWithin(limits)) {

                throw new ScalingException(
                    "Invalid resource requests or limits"
                );
            }
        }
    }

    record MetricSnapshot(
        double cpuUtilization,
        double memoryUtilization,
        long timestamp
    ) {
        MetricSnapshot {
            if (!Double.isFinite(cpuUtilization) ||
                !Double.isFinite(memoryUtilization) ||
                cpuUtilization < 0 ||
                memoryUtilization < 0 ||
                cpuUtilization > 10000 ||
                memoryUtilization > 10000) {

                throw new ScalingException("Invalid metric snapshot");
            }
        }
    }

    record VPARecommendation(
        Resource target,
        String reason
    ) {}

    record ScalingDecision(
        int previousReplicas,
        int desiredReplicas,
        ScalingAction action,
        String reason
    ) {}

    static final class Pod {
        private final String id;
        private final ResourcePolicy policy;
        private Resource actualUsage;
        private PodState state;

        Pod(
            String id,
            ResourcePolicy policy,
            Resource usage
        ) {
            if (id == null || id.isBlank()) {
                throw new ScalingException("Pod identifier is required");
            }

            this.id = id;
            this.policy = Objects.requireNonNull(policy);
            this.actualUsage = Objects.requireNonNull(usage);
            this.state = PodState.PENDING;
        }

        PodState enforceLimits() {
            if (actualUsage.memory() > policy.limits().memory()) {
                state = PodState.OOM_KILLED;
            } else {
                state = PodState.RUNNING;
            }

            return state;
        }

        boolean isCpuThrottled() {
            return actualUsage.cpu() > policy.limits().cpu();
        }

        String id() {
            return id;
        }

        ResourcePolicy policy() {
            return policy;
        }

        PodState state() {
            return state;
        }

        void setState(PodState state) {
            this.state = state;
        }
    }

    interface ScalingPolicy {
        int recommend(
            int currentReplicas,
            MetricSnapshot metrics
        );
    }

    static final class HorizontalPodAutoscaler
        implements ScalingPolicy {

        private final int minimum;
        private final int maximum;
        private final double cpuTarget;
        private final double memoryTarget;

        HorizontalPodAutoscaler(
            int minimum,
            int maximum,
            double cpuTarget,
            double memoryTarget
        ) {
            if (minimum < 1 ||
                maximum < minimum ||
                cpuTarget <= 0 ||
                cpuTarget > 100 ||
                memoryTarget <= 0 ||
                memoryTarget > 100) {

                throw new ScalingException("Invalid HPA configuration");
            }

            this.minimum = minimum;
            this.maximum = maximum;
            this.cpuTarget = cpuTarget;
            this.memoryTarget = memoryTarget;
        }

        @Override
        public int recommend(
            int current,
            MetricSnapshot metrics
        ) {
            if (current < 1) {
                throw new ScalingException("Invalid current replica count");
            }

            int cpuRecommendation = (int) Math.ceil(
                current * metrics.cpuUtilization() / cpuTarget
            );

            int memoryRecommendation = (int) Math.ceil(
                current * metrics.memoryUtilization() / memoryTarget
            );

            return Math.max(
                minimum,
                Math.min(
                    maximum,
                    Math.max(cpuRecommendation, memoryRecommendation)
                )
            );
        }

        ScalingDecision evaluate(
            int current,
            MetricSnapshot metrics
        ) {
            int desired = recommend(current, metrics);

            ScalingAction action =
                desired > current
                    ? ScalingAction.SCALE_UP
                    : desired < current
                        ? ScalingAction.SCALE_DOWN
                        : ScalingAction.NO_CHANGE;

            return new ScalingDecision(
                current,
                desired,
                action,
                "Maximum recommendation across configured metrics"
            );
        }
    }

    static final class VerticalPodAutoscaler {

        private final Resource minimum;
        private final Resource maximum;
        private final double safetyFactor;

        VerticalPodAutoscaler(
            Resource minimum,
            Resource maximum,
            double safetyFactor
        ) {
            if (!minimum.fitsWithin(maximum) ||
                safetyFactor < 1 ||
                !Double.isFinite(safetyFactor)) {

                throw new ScalingException("Invalid VPA policy");
            }

            this.minimum = minimum;
            this.maximum = maximum;
            this.safetyFactor = safetyFactor;
        }

        VPARecommendation recommend(Resource observed) {
            int cpu = (int) Math.ceil(
                observed.cpu() * safetyFactor
            );

            int memory = (int) Math.ceil(
                observed.memory() * safetyFactor
            );

            Resource target = new Resource(
                Math.max(minimum.cpu(), Math.min(maximum.cpu(), cpu)),
                Math.max(
                    minimum.memory(),
                    Math.min(maximum.memory(), memory)
                )
            );

            return new VPARecommendation(
                target,
                "Observed resource usage with safety margin"
            );
        }
    }

    static final class Node {

        private final String id;
        private final Resource capacity;
        private final Resource allocatable;
        private final Map<String, Pod> pods = new LinkedHashMap<>();

        Node(
            String id,
            Resource capacity,
            Resource allocatable
        ) {
            if (id == null ||
                id.isBlank() ||
                !allocatable.fitsWithin(capacity)) {

                throw new ScalingException("Invalid node configuration");
            }

            this.id = id;
            this.capacity = capacity;
            this.allocatable = allocatable;
        }

        Resource allocated() {
            return pods.values().stream()
                .map(pod -> pod.policy().requests())
                .reduce(
                    new Resource(0, 0),
                    Resource::plus
                );
        }

        boolean canSchedule(Pod pod) {
            Resource used = allocated();
            Resource request = pod.policy().requests();

            return (
                used.cpu() + request.cpu() <= allocatable.cpu() &&
                used.memory() + request.memory()
                    <= allocatable.memory()
            );
        }

        boolean schedule(Pod pod) {
            if (!canSchedule(pod) || pods.containsKey(pod.id())) {
                return false;
            }

            pods.put(pod.id(), pod);
            pod.setState(PodState.RUNNING);

            return true;
        }

        boolean isEmpty() {
            return pods.isEmpty();
        }

        String report() {
            Resource used = allocated();

            return String.format(
                Locale.ROOT,
                "%s | Pods=%d | CPU=%d/%dm | Memory=%d/%dMi",
                id,
                pods.size(),
                used.cpu(),
                allocatable.cpu(),
                used.memory(),
                allocatable.memory()
            );
        }
    }

    static final class ClusterAutoscaler {

        private final int minimumNodes;
        private final int maximumNodes;
        private final Resource nodeCapacity;
        private final Resource nodeAllocatable;

        private final List<Node> nodes = new ArrayList<>();
        private int nodeSequence = 1;

        ClusterAutoscaler(
            int minimumNodes,
            int maximumNodes,
            Resource capacity,
            Resource allocatable
        ) {
            if (minimumNodes < 1 ||
                maximumNodes < minimumNodes ||
                !allocatable.fitsWithin(capacity)) {

                throw new ScalingException("Invalid CA configuration");
            }

            this.minimumNodes = minimumNodes;
            this.maximumNodes = maximumNodes;
            this.nodeCapacity = capacity;
            this.nodeAllocatable = allocatable;

            for (int i = 0; i < minimumNodes; i++) {
                addNode();
            }
        }

        private void addNode() {
            if (nodes.size() >= maximumNodes) {
                throw new ScalingException("Maximum nodes reached");
            }

            nodes.add(
                new Node(
                    "worker-" + nodeSequence++,
                    nodeCapacity,
                    nodeAllocatable
                )
            );
        }

        List<Pod> reconcile(List<Pod> pending) {
            List<Pod> unscheduled = new ArrayList<>();

            for (Pod pod : pending) {
                boolean scheduled = scheduleOnExistingNodes(pod);

                if (!scheduled && nodes.size() < maximumNodes) {
                    addNode();
                    scheduled = scheduleOnExistingNodes(pod);
                }

                if (!scheduled) {
                    pod.setState(PodState.UNSCHEDULABLE);
                    unscheduled.add(pod);
                }
            }

            return unscheduled;
        }

        private boolean scheduleOnExistingNodes(Pod pod) {
            return nodes.stream().anyMatch(
                node -> node.schedule(pod)
            );
        }

        boolean removeEmptyNode() {
            if (nodes.size() <= minimumNodes) {
                return false;
            }

            return nodes.removeIf(node -> {
                if (node.isEmpty() && nodes.size() > minimumNodes) {
                    return true;
                }

                return false;
            });
        }

        List<Node> nodes() {
            return Collections.unmodifiableList(nodes);
        }

        void report() {
            nodes.forEach(node -> System.out.println(node.report()));

            System.out.println("Total nodes: " + nodes.size());
        }
    }

    static final class ScalingService {

        private final HorizontalPodAutoscaler hpa;
        private final VerticalPodAutoscaler vpa;
        private final ClusterAutoscaler ca;

        private int replicas;

        ScalingService(
            HorizontalPodAutoscaler hpa,
            VerticalPodAutoscaler vpa,
            ClusterAutoscaler ca,
            int initialReplicas
        ) {
            this.hpa = hpa;
            this.vpa = vpa;
            this.ca = ca;

            if (initialReplicas < 1) {
                throw new ScalingException("Invalid initial replicas");
            }

            this.replicas = initialReplicas;
        }

        ScalingDecision evaluate(MetricSnapshot metrics) {
            ScalingDecision decision = hpa.evaluate(
                replicas,
                metrics
            );

            replicas = decision.desiredReplicas();

            return decision;
        }

        VPARecommendation verticalRecommendation(Resource usage) {
            return vpa.recommend(usage);
        }

        List<Pod> scheduleWorkload(ResourcePolicy policy) {
            List<Pod> workload = new ArrayList<>();

            for (int i = 1; i <= replicas; i++) {
                workload.add(
                    new Pod(
                        "application-" + i,
                        policy,
                        new Resource(200, 300)
                    )
                );
            }

            return ca.reconcile(workload);
        }

        int replicas() {
            return replicas;
        }
    }

    public static void main(String[] args) {

        try {
            System.out.println("KUBERNETES ENTERPRISE SCALING");
            System.out.println("=============================");

            ResourcePolicy applicationPolicy = new ResourcePolicy(
                new Resource(250, 256),
                new Resource(1000, 512)
            );

            HorizontalPodAutoscaler hpa =
                new HorizontalPodAutoscaler(
                    2,
                    10,
                    60,
                    75
                );

            VerticalPodAutoscaler vpa =
                new VerticalPodAutoscaler(
                    new Resource(100, 128),
                    new Resource(2000, 4096),
                    1.20
                );

            ClusterAutoscaler ca = new ClusterAutoscaler(
                1,
                5,
                new Resource(4000, 8192),
                new Resource(3500, 7168)
            );

            ScalingService service = new ScalingService(
                hpa,
                vpa,
                ca,
                3
            );

            // HPA evaluation.
            MetricSnapshot metrics = new MetricSnapshot(
                90,
                80,
                System.currentTimeMillis()
            );

            ScalingDecision decision = service.evaluate(metrics);

            System.out.println("\n1. HPA");
            System.out.println(decision);

            // VPA recommendation.
            VPARecommendation vertical =
                service.verticalRecommendation(
                    new Resource(450, 700)
                );

            System.out.println("\n2. VPA");
            System.out.println("Recommended resources: " + vertical.target());

            // Pod scheduling and node provisioning.
            System.out.println("\n3. CLUSTER AUTOSCALER");

            List<Pod> unscheduled =
                service.scheduleWorkload(applicationPolicy);

            System.out.println(
                "Unscheduled pods: " + unscheduled.size()
            );

            ca.report();

            // Memory limit enforcement.
            System.out.println("\n4. RESOURCE LIMIT ENFORCEMENT");

            Pod memoryPod = new Pod(
                "memory-intensive",
                new ResourcePolicy(
                    new Resource(500, 256),
                    new Resource(1000, 512)
                ),
                new Resource(700, 768)
            );

            System.out.println(
                "Memory pod state: " + memoryPod.enforceLimits()
            );

            Pod cpuPod = new Pod(
                "cpu-intensive",
                new ResourcePolicy(
                    new Resource(250, 256),
                    new Resource(500, 512)
                ),
                new Resource(800, 300)
            );

            System.out.println(
                "CPU throttled: " + cpuPod.isCpuThrottled()
            );

            // Validation failures.
            System.out.println("\n5. VALIDATION");

            try {
                new ResourcePolicy(
                    new Resource(2000, 1024),
                    new Resource(1000, 512)
                );
            } catch (ScalingException exception) {
                System.out.println(
                    "Expected failure: " + exception.getMessage()
                );
            }

            try {
                new HorizontalPodAutoscaler(5, 2, 60, 75);
            } catch (ScalingException exception) {
                System.out.println(
                    "Expected failure: " + exception.getMessage()
                );
            }

            if (decision.desiredReplicas() != 5 ||
                vertical.target().cpu() != 540 ||
                vertical.target().memory() != 840 ||
                memoryPod.state() != PodState.OOM_KILLED) {

                throw new ScalingException("Verification failed");
            }

            System.out.println("\nAll verification checks passed.");

        } catch (ScalingException exception) {
            System.err.println("Scaling failure: " + exception.getMessage());
            System.exit(1);
        }
    }
}
