/**
 * Day 108: CI/CD Pipeline Implementation
 * Implement an end-to-end delivery pipeline that validates source code, builds a container image, scans it, publishes an immutable artifact, and deploys only after required quality gates pass.
 * Java 17 topic implementation using deterministic training data.
 * Compile: javac Day108Scenario.java
 * Run: java Day108Scenario
 */
import java.util.*;
public class Day108Scenario{
 public static void main(String[] args){
  System.out.println("DAY 108 | CI/CD Pipeline Implementation");
  System.out.println("Implement an end-to-end delivery pipeline that validates source code, builds a container image, scans it, publishes an immutable artifact, and deploys only after required quality gates pass.");
  record Stage(String name,int order,String status,List<String> dependencies){}
  List<Stage> stages=List.of(new Stage("source-validation",1,"PASS",List.of()),
new Stage("unit-tests",2,"PASS",List.of("source-validation")),
new Stage("dependency-audit",3,"PASS",List.of("unit-tests")),
new Stage("docker-build",4,"PASS",List.of("dependency-audit")),
new Stage("image-scan",5,"PASS",List.of("docker-build")),
new Stage("publish-and-deploy-staging",6,"PASS",List.of("image-scan")));
  List<Stage> ordered=new ArrayList<>(stages);ordered.sort(Comparator.comparingInt(Stage::order));
  Set<String> completed=new HashSet<>();List<String> blocked=new ArrayList<>();
  for(Stage s:ordered){boolean deps=s.dependencies().stream().allMatch(completed::contains);
   if(deps&&s.status().equals("PASS")){completed.add(s.name());System.out.println("PASS  "+s.name());}
   else{blocked.add(s.name());System.out.println("BLOCK "+s.name());}}
  System.out.println("Completed stages: "+completed.size()+"/"+ordered.size());
  System.out.println("Release gate: "+(completed.size()==ordered.size()?"ALLOWED":"BLOCKED"));
 }
}
