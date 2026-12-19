/** Day 111: Distributed Tracing. Java 17 educational simulation.
 * Compile: javac Day111Scenario.java; Run: java Day111Scenario */
import java.util.*;
public class Day111Scenario{
 record Evidence(String name,String group,double observed,double threshold,String status,String detail){}
 public static void main(String[] args){
  List<Evidence> rows=List.of(
new Evidence("http-server","root",420,250,"WARNING","Root span covers the full request."),
new Evidence("orders-handler","sp-001",160,150,"WARNING","Order orchestration is a major child operation."),
new Evidence("inventory-query","sp-002",45,100,"PASS","Inventory database query is within its span budget."),
new Evidence("payment-provider-call","sp-001",230,200,"WARNING","External payment call is the slowest child span."),
new Evidence("cache-read","sp-002",12,50,"PASS","Cache lookup completed quickly.")
  );
  Set<String> names=new HashSet<>();Map<String,Integer> groups=new TreeMap<>();
  int problem=0,warn=0;double sum=0;
  for(Evidence r:rows){
   if(r.name()==null||r.name().isBlank()||!names.add(r.name()))throw new IllegalArgumentException("Duplicate or empty evidence name.");
   groups.merge(r.group(),1,Integer::sum);sum+=r.observed();
   if(Set.of("FAIL","ERROR","UNAVAILABLE","CRITICAL").contains(r.status()))problem++;
   if(Set.of("WARN","WARNING").contains(r.status()))warn++;
  }
  System.out.println("DAY 111 | Distributed Tracing");
  System.out.println("Represent one request as a trace of related spans, validate parent-child context, and identify the slow service operation that contributes most to end-to-end latency.");
  System.out.printf("Evidence records: %d | mean measurement: %.3f%n",rows.size(),sum/rows.size());
  System.out.println("Group totals: "+groups);
  for(Evidence r:rows)System.out.printf("- %s [%s] %s%n",r.name(),r.status(),r.detail());
  System.out.println("Result: "+(problem>0?"ACTION REQUIRED":warn>0?"REVIEW WARNING":"REVIEW COMPLETE"));
 }
}
