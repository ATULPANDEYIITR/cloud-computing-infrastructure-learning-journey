/*
 * Day 113: High Availability Architecture
 * Model a multi-zone application with redundant nodes, compare healthy capacity against demand, and demonstrate why spreading workloads across independent failure zones reduces single points of failure.
 * C++17 topic implementation using deterministic training data.
 * Compile: g++ -std=c++17 -O2 -Wall -Wextra day_113_high_availability_architecture.cpp -o day113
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
 cout<<"DAY 113 | High Availability Architecture\n"<<"Model a multi-zone application with redundant nodes, compare healthy capacity against demand, and demonstrate why spreading workloads across independent failure zones reduces single points of failure."<<"\n\n";
 struct Node{string name,zone;int capacity;bool healthy;};vector<Node> nodes={{"api-node-a1","zone-a",80,true},
{"api-node-a2","zone-a",80,false},
{"api-node-b1","zone-b",80,true},
{"api-node-c1","zone-c",80,true}};
 int capacity=0,healthy=0;set<string> zones;
 for(const auto&n:nodes){if(n.healthy){capacity+=n.capacity;healthy++;zones.insert(n.zone);}
  cout<<n.name<<" ["<<n.zone<<"] "<<(n.healthy?"HEALTHY":"UNAVAILABLE")<<"\n";}
 cout<<"Healthy nodes="<<healthy<<"/"<<nodes.size()<<", zones="<<zones.size()<<"\n";
 cout<<"Available capacity="<<capacity<<", demand=180, headroom="<<capacity-180<<"\n";
 cout<<"Demand served: "<<(capacity>=180?"yes":"no")<<"\n";
 return 0;
}
