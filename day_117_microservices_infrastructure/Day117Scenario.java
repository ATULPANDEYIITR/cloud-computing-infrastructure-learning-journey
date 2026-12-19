/** Day 117: Microservices Infrastructure. Java 17 sample data analyzer.
 * Compile: javac Day117Scenario.java; Run: java Day117Scenario */
import java.util.*;
public class Day117Scenario{
 record Record(String name,String group,double observed,double threshold,String status,String detail){}
 public static void main(String[] args){List<Record> rows=List.of(new Record("orders-service","business-service",2,2,"HEALTHY","Two healthy replicas registered for the orders route."),
new Record("payments-service","business-service",1,2,"DEGRADED","Only one of two required payment replicas is healthy."),
new Record("inventory-service","business-service",3,2,"HEALTHY","Three healthy replicas registered for inventory."),
new Record("identity-service","platform-service",2,2,"HEALTHY","Identity endpoint has sufficient healthy replicas."));
  Set<String> ids=new HashSet<>();Map<String,Integer> groups=new TreeMap<>();int warnings=0,failures=0;double sum=0;
  for(Record r:rows){if(r.name()==null||r.name().isBlank()||!ids.add(r.name()))throw new IllegalArgumentException("Duplicate record.");
   groups.merge(r.group(),1,Integer::sum);sum+=r.observed();
   if(Set.of("FAIL","ERROR","DEAD_LETTER","DEGRADED").contains(r.status()))failures++;
   if(Set.of("WARNING","WARN").contains(r.status()))warnings++;}
  System.out.println("DAY 117 | Microservices Infrastructure");System.out.println("Model a service registry and API-gateway routing layer, verify that service instances meet minimum healthy capacity, and understand the infrastructure controls required for independent microservice deployment.");
  System.out.printf("Records: %d | mean observation: %.3f | warnings: %d | issues: %d%n",rows.size(),sum/rows.size(),warnings,failures);
  System.out.println("Groups: "+groups);for(Record r:rows)System.out.println("- "+r.name()+" ["+r.status()+"] "+r.detail());
  System.out.println("Review state: "+(failures>0?"ACTION REQUIRED":warnings>0?"REVIEW WARNINGS":"REVIEW COMPLETE"));
 }
}