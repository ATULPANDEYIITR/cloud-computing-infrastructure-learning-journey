/** Day 113: High Availability Architecture. Java 17 educational simulation.
 * Compile: javac Day113Scenario.java; Run: java Day113Scenario */
import java.util.*;
public class Day113Scenario{
 record Evidence(String name,String group,double observed,double threshold,String status,String detail){}
 public static void main(String[] args){
  List<Evidence> rows=List.of(
new Evidence("api-node-a1","zone-a",80,1,"HEALTHY","Healthy API node in availability zone A."),
new Evidence("api-node-a2","zone-a",80,1,"UNAVAILABLE","Node is unavailable and must not receive traffic."),
new Evidence("api-node-b1","zone-b",80,1,"HEALTHY","Healthy API node in availability zone B."),
new Evidence("api-node-c1","zone-c",80,1,"HEALTHY","Healthy API node in availability zone C.")
  );
  Set<String> names=new HashSet<>();Map<String,Integer> groups=new TreeMap<>();
  int problem=0,warn=0;double sum=0;
  for(Evidence r:rows){
   if(r.name()==null||r.name().isBlank()||!names.add(r.name()))throw new IllegalArgumentException("Duplicate or empty evidence name.");
   groups.merge(r.group(),1,Integer::sum);sum+=r.observed();
   if(Set.of("FAIL","ERROR","UNAVAILABLE","CRITICAL").contains(r.status()))problem++;
   if(Set.of("WARN","WARNING").contains(r.status()))warn++;
  }
  System.out.println("DAY 113 | High Availability Architecture");
  System.out.println("Model a multi-zone application with redundant nodes, compare healthy capacity against demand, and demonstrate why spreading workloads across independent failure zones reduces single points of failure.");
  System.out.printf("Evidence records: %d | mean measurement: %.3f%n",rows.size(),sum/rows.size());
  System.out.println("Group totals: "+groups);
  for(Evidence r:rows)System.out.printf("- %s [%s] %s%n",r.name(),r.status(),r.detail());
  System.out.println("Result: "+(problem>0?"ACTION REQUIRED":warn>0?"REVIEW WARNING":"REVIEW COMPLETE"));
 }
}
