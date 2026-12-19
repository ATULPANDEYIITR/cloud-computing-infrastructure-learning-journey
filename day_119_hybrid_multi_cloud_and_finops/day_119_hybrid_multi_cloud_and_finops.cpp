/*
 * Day 119: Hybrid, Multi-Cloud and FinOps
 * Compare cloud and private-infrastructure resource costs, inspect utilization and mandatory tagging, and estimate rightsizing opportunities without confusing cost optimization with reliability reduction.
 * C++17 topic implementation using deterministic training data.
 * Compile: g++ -std=c++17 -O2 -Wall -Wextra day_119_hybrid_multi_cloud_and_finops.cpp -o day119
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
 cout<<"DAY 119 | Hybrid, Multi-Cloud and FinOps\n"<<"Compare cloud and private-infrastructure resource costs, inspect utilization and mandatory tagging, and estimate rightsizing opportunities without confusing cost optimization with reliability reduction."<<"\n\n";
 struct Resource{string name,provider;double cost,util;bool tagged;};vector<Resource> resources={{"aws-compute-prod","AWS",1450,68,true},
{"azure-database-prod","Azure",980,42,true},
{"gcp-analytics-dev","GCP",620,12,false},
{"private-storage","Private",760,35,true},
{"aws-test-cluster","AWS",420,8,true}};
 map<string,double> providers;double total=0,savings=0;int untagged=0;
 for(const auto&r:resources){providers[r.provider]+=r.cost;total+=r.cost;if(!r.tagged){untagged++;cout<<"MISSING TAG "<<r.name<<"\n";}
  if(r.util<20)savings+=r.cost*0.3;}
 for(const auto&p:providers)cout<<p.first<<" spend="<<p.second<<"\n";
 cout<<"Total spend="<<total<<", budget=5000, remaining="<<5000-total<<"\n";
 cout<<"Estimated rightsizing opportunity="<<savings<<", untagged resources="<<untagged<<"\n";
 return 0;
}
