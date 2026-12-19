/* Day 115: Distributed Systems Fundamentals | C++17 evidence summary.
   Compile: g++ -std=c++17 -O2 -Wall -Wextra day_115_distributed_systems_fundamentals.cpp -o day115 */
#include <iostream>
#include <map>
#include <set>
#include <string>
#include <vector>
struct Record{std::string name,group;double observed,threshold;std::string status,detail;};
int main(){
 const std::vector<Record> rows={{"replica-a","partition-0",12,2,"AVAILABLE","Replica A is reachable and stores version 12."},
{"replica-b","partition-0",12,2,"AVAILABLE","Replica B is reachable and stores version 12."},
{"replica-c","partition-0",11,2,"AVAILABLE","Replica C is reachable but one version behind."},
{"replica-d","partition-1",8,2,"AVAILABLE","Replica D is reachable and stores version 8."},
{"replica-e","partition-1",8,2,"UNAVAILABLE","Replica E cannot be reached during the sample partition."}};
 std::set<std::string> ids;std::map<std::string,int> groups;int risks=0;double sum=0;
 for(const auto& r:rows){if(r.name.empty()||!ids.insert(r.name).second)return 2;
  groups[r.group]++;sum+=r.observed;
  if(r.status=="FAIL"||r.status=="ERROR"||r.status=="UNAVAILABLE"||r.status=="CRITICAL")risks++;}
 std::cout<<"DAY 115 | Distributed Systems Fundamentals\n"<<"Model a replicated service across nodes, reason about partitions and replica availability, and compare consistency, availability, and communication trade-offs."<<"\n";
 std::cout<<"Evidence rows: "<<rows.size()<<" | mean observed: "<<sum/rows.size()<<"\n";
 std::cout<<"Groups:\n";for(const auto& g:groups)std::cout<<"  "<<g.first<<": "<<g.second<<"\n";
 for(const auto& r:rows)std::cout<<"- "<<r.name<<" ["<<r.status<<"] "<<r.detail<<"\n";
 std::cout<<"Risk records: "<<risks<<"\n";
}
