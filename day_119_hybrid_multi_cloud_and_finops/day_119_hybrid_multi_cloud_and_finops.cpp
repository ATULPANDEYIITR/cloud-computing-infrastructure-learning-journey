/* Day 119: Hybrid, Multi-Cloud and FinOps | C++17 sample data analyzer.
   Compile: g++ -std=c++17 -O2 -Wall -Wextra day_119_hybrid_multi_cloud_and_finops.cpp -o day119 */
#include <iostream>
#include <map>
#include <set>
#include <string>
#include <vector>
struct Record{std::string name,group;double observed,threshold;std::string status,detail;};
int main(){const std::vector<Record> rows={{"aws-compute-prod","AWS",1450,5000,"TAGGED","Production compute; utilization 68 percent; owner and cost-centre tags present."},
{"azure-database-prod","Azure",980,5000,"TAGGED","Managed database; utilization 42 percent; backup policy retained."},
{"gcp-analytics-dev","GCP",620,5000,"UNTAGGED","Development analytics resource; utilization 12 percent; owner tag missing."},
{"private-storage","Private",760,5000,"TAGGED","Private storage allocation; utilization 35 percent; shared service cost allocated."},
{"aws-test-cluster","AWS",420,5000,"TAGGED","Test cluster; utilization 8 percent; candidate for scheduled shutdown."}};
 std::set<std::string> ids;std::map<std::string,int> groups;int warnings=0,failures=0;double sum=0;
 for(const auto& r:rows){if(r.name.empty()||!ids.insert(r.name).second){std::cerr<<"Duplicate record\n";return 2;}groups[r.group]++;sum+=r.observed;
  if(r.status=="FAIL"||r.status=="ERROR"||r.status=="DEAD_LETTER"||r.status=="DEGRADED")failures++;
  if(r.status=="WARNING"||r.status=="WARN")warnings++;}
 std::cout<<"DAY 119 | Hybrid, Multi-Cloud and FinOps\n"<<"Compare cloud and private-infrastructure resource costs, inspect utilization and mandatory tagging, and estimate rightsizing opportunities without confusing cost optimization with reliability reduction."<<"\n";
 std::cout<<"Records: "<<rows.size()<<" | mean observation: "<<sum/rows.size()<<" | warnings: "<<warnings<<" | issues: "<<failures<<"\n";
 for(const auto& g:groups)std::cout<<g.first<<": "<<g.second<<" records\n";
 for(const auto& r:rows)std::cout<<"- "<<r.name<<" ["<<r.status<<"] "<<r.detail<<"\n";
 std::cout<<"Review state: "<<(failures?"ACTION REQUIRED":warnings?"REVIEW WARNINGS":"REVIEW COMPLETE")<<"\n";
}