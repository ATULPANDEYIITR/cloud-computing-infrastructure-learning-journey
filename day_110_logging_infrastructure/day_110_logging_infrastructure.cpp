/*
 * Day 110: Logging Infrastructure
 * Structured log severity aggregation and correlation investigation.
 * Compile: g++ -std=c++17 -O2 -Wall -Wextra day_110_logging_infrastructure.cpp -o day110
 */
#include <iostream>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>
struct LogEvent{std::string name,service,severity,correlation,detail;};
int main(){
 const std::vector<LogEvent> logs={
  {"gateway-request","api-gateway","INFO","corr-7f21","Request accepted; sensitive fields omitted."},
  {"orders-db-retry","orders","WARN","corr-7f21","Database request retried after transient timeout."},
  {"payment-timeout","payments","ERROR","corr-7f21","Provider timed out; token=[REDACTED]."},
  {"inventory-health","inventory","INFO","corr-91a0","Readiness probe succeeded."},
  {"consumer-recovered","event-consumer","INFO","corr-45b2","Consumer recovered after broker reconnect."}
 };
 std::set<std::string> ids; std::map<std::string,int> levels,services;
 int errors=0;
 for(const auto& log:logs){
  if(log.name.empty()||!ids.insert(log.name).second) throw std::runtime_error("Duplicate or empty log name.");
  if(log.severity!="DEBUG"&&log.severity!="INFO"&&log.severity!="WARN"&&log.severity!="ERROR"&&log.severity!="FATAL")
   throw std::runtime_error("Unsupported log severity.");
  levels[log.severity]++; services[log.service]++;
  if(log.severity=="ERROR"||log.severity=="FATAL") errors++;
 }
 std::cout<<"DAY 110 | Logging Infrastructure\n"<<"Design a structured logging workflow that aggregates events from distributed services, correlates related requests, supports severity-based investigation, and protects sensitive information."<<"\n";
 std::cout<<"Severity totals:\n"; for(auto& x:levels)std::cout<<"  "<<x.first<<": "<<x.second<<"\n";
 std::cout<<"Service totals:\n"; for(auto& x:services)std::cout<<"  "<<x.first<<": "<<x.second<<"\n";
 std::cout<<"\nCorrelation investigation corr-7f21:\n";
 for(const auto& log:logs)if(log.correlation=="corr-7f21")
  std::cout<<"- "<<log.service<<" ["<<log.severity<<"] "<<log.detail<<"\n";
 std::cout<<"Errors present: "<<(errors>0?"yes":"no")<<"\n";
 std::cout<<"Never index credentials or unnecessary personal information.\n";
}
