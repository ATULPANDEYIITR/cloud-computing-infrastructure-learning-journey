/** Day 119: Hybrid, Multi-Cloud and FinOps. Java 17 sample data analyzer.
 * Compile: javac Day119Scenario.java; Run: java Day119Scenario */
import java.util.*;
public class Day119Scenario{
 record Record(String name,String group,double observed,double threshold,String status,String detail){}
 public static void main(String[] args){List<Record> rows=List.of(new Record("aws-compute-prod","AWS",1450,5000,"TAGGED","Production compute; utilization 68 percent; owner and cost-centre tags present."),
new Record("azure-database-prod","Azure",980,5000,"TAGGED","Managed database; utilization 42 percent; backup policy retained."),
new Record("gcp-analytics-dev","GCP",620,5000,"UNTAGGED","Development analytics resource; utilization 12 percent; owner tag missing."),
new Record("private-storage","Private",760,5000,"TAGGED","Private storage allocation; utilization 35 percent; shared service cost allocated."),
new Record("aws-test-cluster","AWS",420,5000,"TAGGED","Test cluster; utilization 8 percent; candidate for scheduled shutdown."));
  Set<String> ids=new HashSet<>();Map<String,Integer> groups=new TreeMap<>();int warnings=0,failures=0;double sum=0;
  for(Record r:rows){if(r.name()==null||r.name().isBlank()||!ids.add(r.name()))throw new IllegalArgumentException("Duplicate record.");
   groups.merge(r.group(),1,Integer::sum);sum+=r.observed();
   if(Set.of("FAIL","ERROR","DEAD_LETTER","DEGRADED").contains(r.status()))failures++;
   if(Set.of("WARNING","WARN").contains(r.status()))warnings++;}
  System.out.println("DAY 119 | Hybrid, Multi-Cloud and FinOps");System.out.println("Compare cloud and private-infrastructure resource costs, inspect utilization and mandatory tagging, and estimate rightsizing opportunities without confusing cost optimization with reliability reduction.");
  System.out.printf("Records: %d | mean observation: %.3f | warnings: %d | issues: %d%n",rows.size(),sum/rows.size(),warnings,failures);
  System.out.println("Groups: "+groups);for(Record r:rows)System.out.println("- "+r.name()+" ["+r.status()+"] "+r.detail());
  System.out.println("Review state: "+(failures>0?"ACTION REQUIRED":warnings>0?"REVIEW WARNINGS":"REVIEW COMPLETE"));
 }
}