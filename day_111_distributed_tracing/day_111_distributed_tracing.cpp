/* Day 111: Distributed Tracing. C++17 sample scenario.
   Build: g++ -std=c++17 -O2 -Wall -Wextra day_111_distributed_tracing.cpp -o day111 */
#include <iostream>
#include <map>
#include <set>
#include <string>
#include <vector>
struct Evidence{std::string name,group;double observed,threshold;std::string status,detail;};
int main(){
 const std::vector<Evidence> rows={
{"http-server","root",420,250,"WARNING","Root span covers the full request."},
{"orders-handler","sp-001",160,150,"WARNING","Order orchestration is a major child operation."},
{"inventory-query","sp-002",45,100,"PASS","Inventory database query is within its span budget."},
{"payment-provider-call","sp-001",230,200,"WARNING","External payment call is the slowest child span."},
{"cache-read","sp-002",12,50,"PASS","Cache lookup completed quickly."}
 };
 std::set<std::string> uniqueNames;std::map<std::string,int> groups;int problem=0,warn=0;double sum=0;
 for(const auto& r:rows){
  if(r.name.empty()||!uniqueNames.insert(r.name).second){std::cerr<<"Duplicate record name\n";return 2;}
  groups[r.group]++;sum+=r.observed;
  if(r.status=="FAIL"||r.status=="ERROR"||r.status=="UNAVAILABLE"||r.status=="CRITICAL")problem++;
  if(r.status=="WARN"||r.status=="WARNING")warn++;
 }
 std::cout<<"DAY 111 | Distributed Tracing\n"<<"Represent one request as a trace of related spans, validate parent-child context, and identify the slow service operation that contributes most to end-to-end latency."<<"\n";
 std::cout<<"Evidence records: "<<rows.size()<<" | mean measurement: "<<sum/rows.size()<<"\n";
 std::cout<<"Group totals:\n";for(const auto& g:groups)std::cout<<"  "<<g.first<<": "<<g.second<<"\n";
 for(const auto& r:rows)std::cout<<"- "<<r.name<<" ["<<r.status<<"] "<<r.detail<<"\n";
 std::cout<<"Result: "<<(problem?"ACTION REQUIRED":warn?"REVIEW WARNING":"REVIEW COMPLETE")<<"\n";
}
