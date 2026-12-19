/** Day 118: Event-Driven Architecture. Java 17 sample data analyzer.
 * Compile: javac Day118Scenario.java; Run: java Day118Scenario */
import java.util.*;
public class Day118Scenario{
 record Record(String name,String group,double observed,double threshold,String status,String detail){}
 public static void main(String[] args){List<Record> rows=List.of(new Record("order-created-1001","orders",1,3,"DELIVERED","Consumer acknowledged the order-created event."),
new Record("payment-authorized-2001","payments",2,3,"RETRIED","First delivery failed transiently; retry succeeded."),
new Record("shipment-requested-3001","shipping",4,3,"DEAD_LETTER","Delivery exceeded retry policy and entered the dead-letter queue."),
new Record("inventory-adjusted-4001","inventory",1,3,"DELIVERED","Inventory consumer acknowledged the event."),
new Record("invoice-generated-5001","billing",1,3,"DELIVERED","Billing consumer completed processing and acknowledged."));
  Set<String> ids=new HashSet<>();Map<String,Integer> groups=new TreeMap<>();int warnings=0,failures=0;double sum=0;
  for(Record r:rows){if(r.name()==null||r.name().isBlank()||!ids.add(r.name()))throw new IllegalArgumentException("Duplicate record.");
   groups.merge(r.group(),1,Integer::sum);sum+=r.observed();
   if(Set.of("FAIL","ERROR","DEAD_LETTER","DEGRADED").contains(r.status()))failures++;
   if(Set.of("WARNING","WARN").contains(r.status()))warnings++;}
  System.out.println("DAY 118 | Event-Driven Architecture");System.out.println("Model event publication, topic-based routing, consumer acknowledgement, bounded retries, and dead-letter handling for asynchronous communication between cloud services.");
  System.out.printf("Records: %d | mean observation: %.3f | warnings: %d | issues: %d%n",rows.size(),sum/rows.size(),warnings,failures);
  System.out.println("Groups: "+groups);for(Record r:rows)System.out.println("- "+r.name()+" ["+r.status()+"] "+r.detail());
  System.out.println("Review state: "+(failures>0?"ACTION REQUIRED":warnings>0?"REVIEW WARNINGS":"REVIEW COMPLETE"));
 }
}