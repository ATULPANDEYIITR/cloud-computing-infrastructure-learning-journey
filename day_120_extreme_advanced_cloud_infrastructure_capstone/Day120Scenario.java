/** Day 120: Extreme Advanced Cloud Infrastructure Capstone. Java 17 sample data analyzer.
 * Compile: javac Day120Scenario.java; Run: java Day120Scenario */
import java.util.*;
public class Day120Scenario{
 record Record(String name,String group,double observed,double threshold,String status,String detail){}
 public static void main(String[] args){List<Record> rows=List.of(new Record("network-foundation","platform",98,90,"PASS","Private networking, segmentation, and controlled ingress are defined."),
new Record("compute-and-kubernetes","platform",92,85,"PASS","Kubernetes nodes are distributed across failure zones with capacity headroom."),
new Record("storage-and-data","data",88,85,"PASS","Encrypted storage, database replication, backup, and restore procedures are documented."),
new Record("infrastructure-as-code","automation",94,85,"PASS","Terraform modules and Ansible configuration are versioned and repeatable."),
new Record("ci-cd-and-supply-chain","delivery",90,85,"PASS","Build, tests, image scan, signing, and environment gates are represented."),
new Record("identity-and-security","security",86,90,"WARNING","Least privilege and encryption are present; key rotation evidence needs improvement."),
new Record("observability-and-sre","operations",84,80,"PASS","Metrics, logs, traces, alert routes, and SLO dashboards are connected."),
new Record("disaster-recovery","resilience",76,85,"WARNING","Backups exist; multi-region recovery exercise evidence is below target."),
new Record("finops-governance","governance",91,80,"PASS","Budgets, owner tags, allocation, and rightsizing reviews are defined."));
  Set<String> ids=new HashSet<>();Map<String,Integer> groups=new TreeMap<>();int warnings=0,failures=0;double sum=0;
  for(Record r:rows){if(r.name()==null||r.name().isBlank()||!ids.add(r.name()))throw new IllegalArgumentException("Duplicate record.");
   groups.merge(r.group(),1,Integer::sum);sum+=r.observed();
   if(Set.of("FAIL","ERROR","DEAD_LETTER","DEGRADED").contains(r.status()))failures++;
   if(Set.of("WARNING","WARN").contains(r.status()))warnings++;}
  System.out.println("DAY 120 | Extreme Advanced Cloud Infrastructure Capstone");System.out.println("Design and assess an enterprise-grade cloud platform that combines secure multi-region infrastructure, Kubernetes, infrastructure as code, CI/CD, distributed services, event processing, observability, high availability, disaster recovery, and FinOps governance.");
  System.out.printf("Records: %d | mean observation: %.3f | warnings: %d | issues: %d%n",rows.size(),sum/rows.size(),warnings,failures);
  System.out.println("Groups: "+groups);for(Record r:rows)System.out.println("- "+r.name()+" ["+r.status()+"] "+r.detail());
  System.out.println("Review state: "+(failures>0?"ACTION REQUIRED":warnings>0?"REVIEW WARNINGS":"REVIEW COMPLETE"));
 }
}