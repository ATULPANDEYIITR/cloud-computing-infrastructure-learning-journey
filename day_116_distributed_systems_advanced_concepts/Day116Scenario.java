/** Day 116: Distributed Systems Advanced Concepts. Java 17 evidence summary.
 * Compile: javac Day116Scenario.java; Run: java Day116Scenario */
import java.util.*;
public class Day116Scenario{
 record Evidence(String name,String group,double observed,double threshold,String status,String detail){}
 public static void main(String[] args){
  List<Evidence> rows=List.of(new Evidence("node-1","cluster",1,3,"HEALTHY","Healthy voter; current term 9; candidate vote granted."),
new Evidence("node-2","cluster",1,3,"HEALTHY","Healthy voter; current term 9; candidate vote granted."),
new Evidence("node-3","cluster",1,3,"HEALTHY","Healthy voter; current term 9; candidate vote granted."),
new Evidence("node-4","cluster",0,3,"UNAVAILABLE","Node is isolated by the network partition."),
new Evidence("node-5","cluster",0,3,"UNAVAILABLE","Node is isolated by the network partition."));
  Set<String> ids=new HashSet<>();Map<String,Integer> groups=new TreeMap<>();int risks=0;double sum=0;
  for(Evidence r:rows){if(r.name()==null||r.name().isBlank()||!ids.add(r.name()))throw new IllegalArgumentException("Duplicate record.");
   groups.merge(r.group(),1,Integer::sum);sum+=r.observed();
   if(Set.of("FAIL","ERROR","UNAVAILABLE","CRITICAL").contains(r.status()))risks++;}
  System.out.println("DAY 116 | Distributed Systems Advanced Concepts");System.out.println("Apply the CAP theorem carefully, calculate quorum requirements, and inspect a simplified leader-election result while distinguishing consensus from eventual convergence.");
  System.out.printf("Evidence rows: %d | mean observed: %.3f%n",rows.size(),sum/rows.size());
  System.out.println("Groups: "+groups);for(Evidence r:rows)System.out.println("- "+r.name()+" ["+r.status()+"] "+r.detail());
  System.out.println("Risk records: "+risks);
 }
}
