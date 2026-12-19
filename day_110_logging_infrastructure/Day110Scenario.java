/**
 * Day 110: Logging Infrastructure.
 * Run: javac Day110Scenario.java && java Day110Scenario
 */
import java.util.*;
public class Day110Scenario {
 record LogEvent(String name,String service,String severity,String correlation,String detail){}
 public static void main(String[] args){
  List<LogEvent> logs=List.of(
   new LogEvent("gateway-request","api-gateway","INFO","corr-7f21","Request accepted; sensitive fields omitted."),
   new LogEvent("orders-db-retry","orders","WARN","corr-7f21","Database request retried after transient timeout."),
   new LogEvent("payment-timeout","payments","ERROR","corr-7f21","Provider timed out; token=[REDACTED]."),
   new LogEvent("inventory-health","inventory","INFO","corr-91a0","Readiness probe succeeded."),
   new LogEvent("consumer-recovered","event-consumer","INFO","corr-45b2","Consumer recovered after broker reconnect.")
  );
  Set<String> ids=new HashSet<>(); Map<String,Integer> levels=new TreeMap<>(),services=new TreeMap<>(); int errors=0;
  Set<String> valid=Set.of("DEBUG","INFO","WARN","ERROR","FATAL");
  for(LogEvent log:logs){
   if(log.name()==null||log.name().isBlank()||!ids.add(log.name()))throw new IllegalArgumentException("Duplicate or empty log name.");
   if(!valid.contains(log.severity()))throw new IllegalArgumentException("Invalid severity.");
   levels.merge(log.severity(),1,Integer::sum);services.merge(log.service(),1,Integer::sum);
   if(log.severity().equals("ERROR")||log.severity().equals("FATAL"))errors++;
  }
  System.out.println("DAY 110 | Logging Infrastructure");
  System.out.println("Design a structured logging workflow that aggregates events from distributed services, correlates related requests, supports severity-based investigation, and protects sensitive information.");
  System.out.println("\nSeverity totals: "+levels+"\nEvents by service: "+services);
  System.out.println("\nCorrelation investigation corr-7f21:");
  logs.stream().filter(x->x.correlation().equals("corr-7f21"))
      .forEach(x->System.out.println("- "+x.service()+" ["+x.severity()+"] "+x.detail()));
  System.out.println("\nErrors present: "+(errors>0));
  System.out.println("Redact credentials and personal data before indexing logs.");
 }
}
