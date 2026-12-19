/*
 * Day 111: Distributed Tracing
 * Represent one request as a trace of related spans, validate parent-child context, and identify the slow service operation that contributes most to end-to-end latency.
 * C++17 topic implementation using deterministic training data.
 * Compile: g++ -std=c++17 -O2 -Wall -Wextra day_111_distributed_tracing.cpp -o day111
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
 cout<<"DAY 111 | Distributed Tracing\n"<<"Represent one request as a trace of related spans, validate parent-child context, and identify the slow service operation that contributes most to end-to-end latency."<<"\n\n";
 struct Span{string id,parent,name,service;double duration,limit;};
 vector<Span> spans={{"sp-001","","http-server","api-gateway",420,250},
{"sp-002","sp-001","orders-handler","orders",160,150},
{"sp-003","sp-002","inventory-query","inventory",45,100},
{"sp-004","sp-001","payment-provider-call","payments",230,200},
{"sp-005","sp-002","cache-read","redis",12,50}};set<string> ids;for(const auto&x:spans)ids.insert(x.id);
 int orphans=0,slow=0;double maximum=0;string slowest;
 for(const auto&x:spans){if(!x.parent.empty()&&!ids.count(x.parent)){orphans++;cout<<"ORPHAN "<<x.id<<"\n";}
  if(x.duration>x.limit){slow++;cout<<"SLOW "<<x.service<<"."<<x.name<<" "<<x.duration<<" ms\n";}
  if(x.duration>maximum){maximum=x.duration;slowest=x.name;}}
 cout<<"Span count="<<spans.size()<<", slow spans="<<slow<<", orphan spans="<<orphans<<"\n";
 cout<<"Largest span duration="<<maximum<<" ms ("<<slowest<<")\n";
 return 0;
}
