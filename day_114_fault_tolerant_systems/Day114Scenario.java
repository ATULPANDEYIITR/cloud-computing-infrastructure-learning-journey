/** Day 114: Fault-Tolerant Systems. Java 17 evidence summary.
 * Compile: javac Day114Scenario.java; Run: java Day114Scenario */
import java.util.*;
public class Day114Scenario{
 record Evidence(String name,String group,double observed,double threshold,String status,String detail){}
 public static void main(String[] args){
  List<Evidence> rows=List.of(new Evidence("payment-provider","external-dependency",3,3,"WARNING","Three consecutive failed calls open the circuit breaker."),
new Evidence("email-provider","external-dependency",1,3,"PASS","One transient failure is recovered within the bounded retry policy."),
new Evidence("worker-pool","bulkhead",7,6,"WARNING","Seven requests arrive while the pool and queue can admit six."));
  Set<String> ids=new HashSet<>();Map<String,Integer> groups=new TreeMap<>();int risks=0;double sum=0;
  for(Evidence r:rows){if(r.name()==null||r.name().isBlank()||!ids.add(r.name()))throw new IllegalArgumentException("Duplicate record.");
   groups.merge(r.group(),1,Integer::sum);sum+=r.observed();
   if(Set.of("FAIL","ERROR","UNAVAILABLE","CRITICAL").contains(r.status()))risks++;}
  System.out.println("DAY 114 | Fault-Tolerant Systems");System.out.println("Evaluate retry policies, exponential backoff, circuit breakers, and bulkheads so that transient failures do not cascade into a larger service outage.");
  System.out.printf("Evidence rows: %d | mean observed: %.3f%n",rows.size(),sum/rows.size());
  System.out.println("Groups: "+groups);for(Evidence r:rows)System.out.println("- "+r.name()+" ["+r.status()+"] "+r.detail());
  System.out.println("Risk records: "+risks);
 }
}
