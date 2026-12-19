/**
 * Day 119: Hybrid, Multi-Cloud and FinOps
 * Compare cloud and private-infrastructure resource costs, inspect utilization and mandatory tagging, and estimate rightsizing opportunities without confusing cost optimization with reliability reduction.
 * Java 17 topic implementation using deterministic training data.
 * Compile: javac Day119Scenario.java
 * Run: java Day119Scenario
 */
import java.util.*;
public class Day119Scenario{
 public static void main(String[] args){
  System.out.println("DAY 119 | Hybrid, Multi-Cloud and FinOps");
  System.out.println("Compare cloud and private-infrastructure resource costs, inspect utilization and mandatory tagging, and estimate rightsizing opportunities without confusing cost optimization with reliability reduction.");
  record Resource(String name,String provider,double cost,double utilization,boolean tagged){}
  List<Resource> resources=List.of(new Resource("aws-compute-prod","AWS",1450,68,true),
new Resource("azure-database-prod","Azure",980,42,true),
new Resource("gcp-analytics-dev","GCP",620,12,false),
new Resource("private-storage","Private",760,35,true),
new Resource("aws-test-cluster","AWS",420,8,true));Map<String,Double> providerSpend=new TreeMap<>();double total=0,saving=0;int untagged=0;
  for(Resource r:resources){providerSpend.merge(r.provider(),r.cost(),Double::sum);total+=r.cost();
   if(!r.tagged()){untagged++;System.out.println("MISSING TAG "+r.name());}
   if(r.utilization()<20)saving+=r.cost()*0.3;}
  System.out.println("Provider spend: "+providerSpend);
  System.out.printf("Total spend=%.2f, budget=%.2f, headroom=%.2f%n",total,5000,5000-total);
  System.out.printf("Estimated rightsizing opportunity=%.2f, untagged resources=%d%n",saving,untagged);
 }
}
