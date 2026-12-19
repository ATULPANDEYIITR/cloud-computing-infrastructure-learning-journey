/** Day 115: Distributed Systems Fundamentals. Java 17 evidence summary.
 * Compile: javac Day115Scenario.java; Run: java Day115Scenario */
import java.util.*;
public class Day115Scenario{
 record Evidence(String name,String group,double observed,double threshold,String status,String detail){}
 public static void main(String[] args){
  List<Evidence> rows=List.of(new Evidence("replica-a","partition-0",12,2,"AVAILABLE","Replica A is reachable and stores version 12."),
new Evidence("replica-b","partition-0",12,2,"AVAILABLE","Replica B is reachable and stores version 12."),
new Evidence("replica-c","partition-0",11,2,"AVAILABLE","Replica C is reachable but one version behind."),
new Evidence("replica-d","partition-1",8,2,"AVAILABLE","Replica D is reachable and stores version 8."),
new Evidence("replica-e","partition-1",8,2,"UNAVAILABLE","Replica E cannot be reached during the sample partition."));
  Set<String> ids=new HashSet<>();Map<String,Integer> groups=new TreeMap<>();int risks=0;double sum=0;
  for(Evidence r:rows){if(r.name()==null||r.name().isBlank()||!ids.add(r.name()))throw new IllegalArgumentException("Duplicate record.");
   groups.merge(r.group(),1,Integer::sum);sum+=r.observed();
   if(Set.of("FAIL","ERROR","UNAVAILABLE","CRITICAL").contains(r.status()))risks++;}
  System.out.println("DAY 115 | Distributed Systems Fundamentals");System.out.println("Model a replicated service across nodes, reason about partitions and replica availability, and compare consistency, availability, and communication trade-offs.");
  System.out.printf("Evidence rows: %d | mean observed: %.3f%n",rows.size(),sum/rows.size());
  System.out.println("Groups: "+groups);for(Evidence r:rows)System.out.println("- "+r.name()+" ["+r.status()+"] "+r.detail());
  System.out.println("Risk records: "+risks);
 }
}
