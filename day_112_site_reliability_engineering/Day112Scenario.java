/** Day 112: Site Reliability Engineering. Java 17 educational simulation.
 * Compile: javac Day112Scenario.java; Run: java Day112Scenario */
import java.util.*;
public class Day112Scenario{
 record Evidence(String name,String group,double observed,double threshold,String status,String detail){}
 public static void main(String[] args){
  List<Evidence> rows=List.of(
new Evidence("public-api","availability",99910,100000,"PASS","Good requests in the 30-day measurement window."),
new Evidence("checkout","availability",99820,100000,"FAIL","Observed availability is below the 99.9 percent objective."),
new Evidence("payments","availability",99995,100000,"PASS","Observed availability exceeds the 99.95 percent objective."),
new Evidence("latency-objective","latency",99500,100000,"PASS","99.5 percent of requests met the latency target.")
  );
  Set<String> names=new HashSet<>();Map<String,Integer> groups=new TreeMap<>();
  int problem=0,warn=0;double sum=0;
  for(Evidence r:rows){
   if(r.name()==null||r.name().isBlank()||!names.add(r.name()))throw new IllegalArgumentException("Duplicate or empty evidence name.");
   groups.merge(r.group(),1,Integer::sum);sum+=r.observed();
   if(Set.of("FAIL","ERROR","UNAVAILABLE","CRITICAL").contains(r.status()))problem++;
   if(Set.of("WARN","WARNING").contains(r.status()))warn++;
  }
  System.out.println("DAY 112 | Site Reliability Engineering");
  System.out.println("Use service-level indicators and objectives to measure reliability, calculate error budgets over a rolling window, and connect reliability evidence to incident and release decisions.");
  System.out.printf("Evidence records: %d | mean measurement: %.3f%n",rows.size(),sum/rows.size());
  System.out.println("Group totals: "+groups);
  for(Evidence r:rows)System.out.printf("- %s [%s] %s%n",r.name(),r.status(),r.detail());
  System.out.println("Result: "+(problem>0?"ACTION REQUIRED":warn>0?"REVIEW WARNING":"REVIEW COMPLETE"));
 }
}
