/* Day 112: Site Reliability Engineering. C++17 sample scenario.
   Build: g++ -std=c++17 -O2 -Wall -Wextra day_112_site_reliability_engineering.cpp -o day112 */
#include <iostream>
#include <map>
#include <set>
#include <string>
#include <vector>
struct Evidence{std::string name,group;double observed,threshold;std::string status,detail;};
int main(){
 const std::vector<Evidence> rows={
{"public-api","availability",99910,100000,"PASS","Good requests in the 30-day measurement window."},
{"checkout","availability",99820,100000,"FAIL","Observed availability is below the 99.9 percent objective."},
{"payments","availability",99995,100000,"PASS","Observed availability exceeds the 99.95 percent objective."},
{"latency-objective","latency",99500,100000,"PASS","99.5 percent of requests met the latency target."}
 };
 std::set<std::string> uniqueNames;std::map<std::string,int> groups;int problem=0,warn=0;double sum=0;
 for(const auto& r:rows){
  if(r.name.empty()||!uniqueNames.insert(r.name).second){std::cerr<<"Duplicate record name\n";return 2;}
  groups[r.group]++;sum+=r.observed;
  if(r.status=="FAIL"||r.status=="ERROR"||r.status=="UNAVAILABLE"||r.status=="CRITICAL")problem++;
  if(r.status=="WARN"||r.status=="WARNING")warn++;
 }
 std::cout<<"DAY 112 | Site Reliability Engineering\n"<<"Use service-level indicators and objectives to measure reliability, calculate error budgets over a rolling window, and connect reliability evidence to incident and release decisions."<<"\n";
 std::cout<<"Evidence records: "<<rows.size()<<" | mean measurement: "<<sum/rows.size()<<"\n";
 std::cout<<"Group totals:\n";for(const auto& g:groups)std::cout<<"  "<<g.first<<": "<<g.second<<"\n";
 for(const auto& r:rows)std::cout<<"- "<<r.name<<" ["<<r.status<<"] "<<r.detail<<"\n";
 std::cout<<"Result: "<<(problem?"ACTION REQUIRED":warn?"REVIEW WARNING":"REVIEW COMPLETE")<<"\n";
}
