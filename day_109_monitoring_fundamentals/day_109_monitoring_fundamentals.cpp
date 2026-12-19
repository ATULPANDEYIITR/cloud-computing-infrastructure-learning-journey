/*
 * Day 109: Monitoring Fundamentals
 * Collect infrastructure and application measurements, compare them with warning and critical thresholds, and turn raw telemetry into actionable health signals.
 * C++17 topic implementation using deterministic training data.
 * Compile: g++ -std=c++17 -O2 -Wall -Wextra day_109_monitoring_fundamentals.cpp -o day109
 */
#include <algorithm>
#include <iomanip>
#include <iostream>
#include <map>
#include <set>
#include <string>
#include <vector>
using namespace std;
int main(){
 cout<<"DAY 109 | Monitoring Fundamentals\n"<<"Collect infrastructure and application measurements, compare them with warning and critical thresholds, and turn raw telemetry into actionable health signals."<<"\n\n";
 struct Metric{string name;double value,warning,critical;bool higherBetter;string unit;};
 vector<Metric> metrics={{"api-cpu-utilization",82,75,90,false,"percent"},
{"worker-memory-utilization",71,80,92,false,"percent"},
{"persistent-disk-utilization",88,80,95,false,"percent"},
{"api-p95-latency",260,200,400,false,"ms"},
{"api-error-rate",0.7,1,3,false,"percent"},
{"service-availability",99.97,99.9,99.5,true,"percent"}};int normal=0,warnings=0,critical=0;
 for(const auto&m:metrics){string state;
  if(m.higherBetter)state=m.value<=m.critical?"CRITICAL":m.value<=m.warning?"WARNING":"NORMAL";
  else state=m.value>=m.critical?"CRITICAL":m.value>=m.warning?"WARNING":"NORMAL";
  if(state=="NORMAL")normal++;else if(state=="WARNING")warnings++;else critical++;
  cout<<m.name<<": "<<m.value<<" "<<m.unit<<" => "<<state<<"\n";}
 cout<<"Totals: normal="<<normal<<", warning="<<warnings<<", critical="<<critical<<"\n";
 return 0;
}
