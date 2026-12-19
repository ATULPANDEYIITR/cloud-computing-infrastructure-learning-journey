/**
 * Day 111: Distributed Tracing
 * Represent one request as a trace of related spans, validate parent-child context, and identify the slow service operation that contributes most to end-to-end latency.
 * Java 17 topic implementation using deterministic training data.
 * Compile: javac Day111Scenario.java
 * Run: java Day111Scenario
 */
import java.util.*;
public class Day111Scenario{
 public static void main(String[] args){
  System.out.println("DAY 111 | Distributed Tracing");
  System.out.println("Represent one request as a trace of related spans, validate parent-child context, and identify the slow service operation that contributes most to end-to-end latency.");
  record Span(String id,String parent,String name,String service,double duration,double limit){}
  List<Span> spans=List.of(new Span("sp-001","","http-server","api-gateway",420,250),
new Span("sp-002","sp-001","orders-handler","orders",160,150),
new Span("sp-003","sp-002","inventory-query","inventory",45,100),
new Span("sp-004","sp-001","payment-provider-call","payments",230,200),
new Span("sp-005","sp-002","cache-read","redis",12,50));Set<String> ids=new HashSet<>();spans.forEach(x->ids.add(x.id()));
  int orphans=0,slow=0;double maximum=0;String slowest="";
  for(Span x:spans){if(!x.parent().isEmpty()&&!ids.contains(x.parent())){orphans++;System.out.println("ORPHAN "+x.id());}
   if(x.duration()>x.limit()){slow++;System.out.printf("SLOW %s.%s %.1f ms%n",x.service(),x.name(),x.duration());}
   if(x.duration()>maximum){maximum=x.duration();slowest=x.name();}}
  System.out.printf("Spans=%d, slow=%d, orphan=%d%nLargest duration=%.1f ms (%s)%n",spans.size(),slow,orphans,maximum,slowest);
 }
}
