/**
 * Day 113: High Availability Architecture
 * Model a multi-zone application with redundant nodes, compare healthy capacity against demand, and demonstrate why spreading workloads across independent failure zones reduces single points of failure.
 * Java 17 topic implementation using deterministic training data.
 * Compile: javac Day113Scenario.java
 * Run: java Day113Scenario
 */
import java.util.*;
public class Day113Scenario{
 public static void main(String[] args){
  System.out.println("DAY 113 | High Availability Architecture");
  System.out.println("Model a multi-zone application with redundant nodes, compare healthy capacity against demand, and demonstrate why spreading workloads across independent failure zones reduces single points of failure.");
  record Node(String name,String zone,int capacity,boolean healthy){}
  List<Node> nodes=List.of(new Node("api-node-a1","zone-a",80,true),
new Node("api-node-a2","zone-a",80,false),
new Node("api-node-b1","zone-b",80,true),
new Node("api-node-c1","zone-c",80,true));int capacity=0,healthy=0;Set<String> zones=new TreeSet<>();
  for(Node n:nodes){if(n.healthy()){capacity+=n.capacity();healthy++;zones.add(n.zone());}
   System.out.printf("%s [%s] %s%n",n.name(),n.zone(),n.healthy()?"HEALTHY":"UNAVAILABLE");}
  System.out.printf("Healthy nodes=%d/%d, zones=%d%n",healthy,nodes.size(),zones.size());
  System.out.printf("Capacity=%d, demand=%d, headroom=%d%nDemand served: %s%n",capacity,180,capacity-180,capacity>=180);
 }
}
