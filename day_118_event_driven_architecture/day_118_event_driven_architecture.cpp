/* Day 118: Event-Driven Architecture | C++17 sample data analyzer.
   Compile: g++ -std=c++17 -O2 -Wall -Wextra day_118_event_driven_architecture.cpp -o day118 */
#include <iostream>
#include <map>
#include <set>
#include <string>
#include <vector>
struct Record{std::string name,group;double observed,threshold;std::string status,detail;};
int main(){const std::vector<Record> rows={{"order-created-1001","orders",1,3,"DELIVERED","Consumer acknowledged the order-created event."},
{"payment-authorized-2001","payments",2,3,"RETRIED","First delivery failed transiently; retry succeeded."},
{"shipment-requested-3001","shipping",4,3,"DEAD_LETTER","Delivery exceeded retry policy and entered the dead-letter queue."},
{"inventory-adjusted-4001","inventory",1,3,"DELIVERED","Inventory consumer acknowledged the event."},
{"invoice-generated-5001","billing",1,3,"DELIVERED","Billing consumer completed processing and acknowledged."}};
 std::set<std::string> ids;std::map<std::string,int> groups;int warnings=0,failures=0;double sum=0;
 for(const auto& r:rows){if(r.name.empty()||!ids.insert(r.name).second){std::cerr<<"Duplicate record\n";return 2;}groups[r.group]++;sum+=r.observed;
  if(r.status=="FAIL"||r.status=="ERROR"||r.status=="DEAD_LETTER"||r.status=="DEGRADED")failures++;
  if(r.status=="WARNING"||r.status=="WARN")warnings++;}
 std::cout<<"DAY 118 | Event-Driven Architecture\n"<<"Model event publication, topic-based routing, consumer acknowledgement, bounded retries, and dead-letter handling for asynchronous communication between cloud services."<<"\n";
 std::cout<<"Records: "<<rows.size()<<" | mean observation: "<<sum/rows.size()<<" | warnings: "<<warnings<<" | issues: "<<failures<<"\n";
 for(const auto& g:groups)std::cout<<g.first<<": "<<g.second<<" records\n";
 for(const auto& r:rows)std::cout<<"- "<<r.name<<" ["<<r.status<<"] "<<r.detail<<"\n";
 std::cout<<"Review state: "<<(failures?"ACTION REQUIRED":warnings?"REVIEW WARNINGS":"REVIEW COMPLETE")<<"\n";
}