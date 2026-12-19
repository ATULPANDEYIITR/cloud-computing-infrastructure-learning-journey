/* Day 114: Fault-Tolerant Systems | C++17 evidence summary.
   Compile: g++ -std=c++17 -O2 -Wall -Wextra day_114_fault_tolerant_systems.cpp -o day114 */
#include <iostream>
#include <map>
#include <set>
#include <string>
#include <vector>
struct Record{std::string name,group;double observed,threshold;std::string status,detail;};
int main(){
 const std::vector<Record> rows={{"payment-provider","external-dependency",3,3,"WARNING","Three consecutive failed calls open the circuit breaker."},
{"email-provider","external-dependency",1,3,"PASS","One transient failure is recovered within the bounded retry policy."},
{"worker-pool","bulkhead",7,6,"WARNING","Seven requests arrive while the pool and queue can admit six."}};
 std::set<std::string> ids;std::map<std::string,int> groups;int risks=0;double sum=0;
 for(const auto& r:rows){if(r.name.empty()||!ids.insert(r.name).second)return 2;
  groups[r.group]++;sum+=r.observed;
  if(r.status=="FAIL"||r.status=="ERROR"||r.status=="UNAVAILABLE"||r.status=="CRITICAL")risks++;}
 std::cout<<"DAY 114 | Fault-Tolerant Systems\n"<<"Evaluate retry policies, exponential backoff, circuit breakers, and bulkheads so that transient failures do not cascade into a larger service outage."<<"\n";
 std::cout<<"Evidence rows: "<<rows.size()<<" | mean observed: "<<sum/rows.size()<<"\n";
 std::cout<<"Groups:\n";for(const auto& g:groups)std::cout<<"  "<<g.first<<": "<<g.second<<"\n";
 for(const auto& r:rows)std::cout<<"- "<<r.name<<" ["<<r.status<<"] "<<r.detail<<"\n";
 std::cout<<"Risk records: "<<risks<<"\n";
}
