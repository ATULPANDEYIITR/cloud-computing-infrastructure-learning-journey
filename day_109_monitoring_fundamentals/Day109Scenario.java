/**
 * Day 109: Monitoring Fundamentals
 * Collect infrastructure and application measurements, compare them with warning and critical thresholds, and turn raw telemetry into actionable health signals.
 * Java 17 topic implementation using deterministic training data.
 * Compile: javac Day109Scenario.java
 * Run: java Day109Scenario
 */
import java.util.*;
public class Day109Scenario{
 public static void main(String[] args){
  System.out.println("DAY 109 | Monitoring Fundamentals");
  System.out.println("Collect infrastructure and application measurements, compare them with warning and critical thresholds, and turn raw telemetry into actionable health signals.");
  record Metric(String name,double value,double warning,double critical,boolean higherBetter,String unit){}
  List<Metric> metrics=List.of(new Metric("api-cpu-utilization",82,75,90,false,"percent"),
new Metric("worker-memory-utilization",71,80,92,false,"percent"),
new Metric("persistent-disk-utilization",88,80,95,false,"percent"),
new Metric("api-p95-latency",260,200,400,false,"ms"),
new Metric("api-error-rate",0.7,1,3,false,"percent"),
new Metric("service-availability",99.97,99.9,99.5,true,"percent"));int normal=0,warnings=0,critical=0;
  for(Metric m:metrics){String state=m.higherBetter()?(m.value()<=m.critical()?"CRITICAL":m.value()<=m.warning()?"WARNING":"NORMAL"):
      (m.value()>=m.critical()?"CRITICAL":m.value()>=m.warning()?"WARNING":"NORMAL");
   if(state.equals("NORMAL"))normal++;else if(state.equals("WARNING"))warnings++;else critical++;
   System.out.printf("%s: %.3f %s => %s%n",m.name(),m.value(),m.unit(),state);}
  System.out.printf("Totals: normal=%d, warning=%d, critical=%d%n",normal,warnings,critical);
 }
}
