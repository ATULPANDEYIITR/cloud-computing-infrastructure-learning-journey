/**
 * Day 115: Distributed Systems Fundamentals
 * Model a replicated service across nodes, reason about partitions and replica availability, and compare consistency, availability, and communication trade-offs.
 * Java 17 topic implementation using deterministic training data.
 * Compile: javac Day115Scenario.java
 * Run: java Day115Scenario
 */
import java.util.*;
public class Day115Scenario{
 public static void main(String[] args){
  System.out.println("DAY 115 | Distributed Systems Fundamentals");
  System.out.println("Model a replicated service across nodes, reason about partitions and replica availability, and compare consistency, availability, and communication trade-offs.");
  record Replica(String name,String partition,int version,boolean available){}
  List<Replica> replicas=List.of(new Replica("replica-a","partition-0",12,true),
new Replica("replica-b","partition-0",12,true),
new Replica("replica-c","partition-0",11,true),
new Replica("replica-d","partition-1",8,true),
new Replica("replica-e","partition-1",8,false));Map<String,List<Integer>> versions=new TreeMap<>();Map<String,Integer> total=new TreeMap<>(),reachable=new TreeMap<>();
  for(Replica r:replicas){total.merge(r.partition(),1,Integer::sum);if(r.available()){reachable.merge(r.partition(),1,Integer::sum);versions.computeIfAbsent(r.partition(),k->new ArrayList<>()).add(r.version());}}
  for(String p:total.keySet()){List<Integer> v=versions.getOrDefault(p,List.of());int skew=v.isEmpty()?0:Collections.max(v)-Collections.min(v);int count=reachable.getOrDefault(p,0);
   System.out.printf("%s: reachable=%d/%d, quorum=%d => %s, version skew=%d%n",p,count,total.get(p),2,count>=2?"available":"below quorum",skew);}
 }
}
