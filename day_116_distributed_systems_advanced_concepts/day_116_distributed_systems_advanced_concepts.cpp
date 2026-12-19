/* Day 116: Distributed Systems Advanced Concepts | C++17 evidence summary.
   Compile: g++ -std=c++17 -O2 -Wall -Wextra day_116_distributed_systems_advanced_concepts.cpp -o day116 */
#include <iostream>
#include <map>
#include <set>
#include <string>
#include <vector>
struct Record{std::string name,group;double observed,threshold;std::string status,detail;};
int main(){
 const std::vector<Record> rows={{"node-1","cluster",1,3,"HEALTHY","Healthy voter; current term 9; candidate vote granted."},
{"node-2","cluster",1,3,"HEALTHY","Healthy voter; current term 9; candidate vote granted."},
{"node-3","cluster",1,3,"HEALTHY","Healthy voter; current term 9; candidate vote granted."},
{"node-4","cluster",0,3,"UNAVAILABLE","Node is isolated by the network partition."},
{"node-5","cluster",0,3,"UNAVAILABLE","Node is isolated by the network partition."}};
 std::set<std::string> ids;std::map<std::string,int> groups;int risks=0;double sum=0;
 for(const auto& r:rows){if(r.name.empty()||!ids.insert(r.name).second)return 2;
  groups[r.group]++;sum+=r.observed;
  if(r.status=="FAIL"||r.status=="ERROR"||r.status=="UNAVAILABLE"||r.status=="CRITICAL")risks++;}
 std::cout<<"DAY 116 | Distributed Systems Advanced Concepts\n"<<"Apply the CAP theorem carefully, calculate quorum requirements, and inspect a simplified leader-election result while distinguishing consensus from eventual convergence."<<"\n";
 std::cout<<"Evidence rows: "<<rows.size()<<" | mean observed: "<<sum/rows.size()<<"\n";
 std::cout<<"Groups:\n";for(const auto& g:groups)std::cout<<"  "<<g.first<<": "<<g.second<<"\n";
 for(const auto& r:rows)std::cout<<"- "<<r.name<<" ["<<r.status<<"] "<<r.detail<<"\n";
 std::cout<<"Risk records: "<<risks<<"\n";
}
