/*
 * Day 115: Distributed Systems Fundamentals
 * Model a replicated service across nodes, reason about partitions and replica availability, and compare consistency, availability, and communication trade-offs.
 * C++17 topic implementation using deterministic training data.
 * Compile: g++ -std=c++17 -O2 -Wall -Wextra day_115_distributed_systems_fundamentals.cpp -o day115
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
 cout<<"DAY 115 | Distributed Systems Fundamentals\n"<<"Model a replicated service across nodes, reason about partitions and replica availability, and compare consistency, availability, and communication trade-offs."<<"\n\n";
 struct Replica{string name,partition;int version;bool available;};vector<Replica> replicas={{"replica-a","partition-0",12,true},
{"replica-b","partition-0",12,true},
{"replica-c","partition-0",11,true},
{"replica-d","partition-1",8,true},
{"replica-e","partition-1",8,false}};
 map<string,vector<int>> versions;map<string,int> total,reachable;
 for(const auto&r:replicas){total[r.partition]++;if(r.available){reachable[r.partition]++;versions[r.partition].push_back(r.version);}}
 for(const auto& item:total){auto p=item.first;auto v=versions[p];int skew=0;if(!v.empty()){auto mm=minmax_element(v.begin(),v.end());skew=*mm.second-*mm.first;}
  cout<<p<<": reachable="<<reachable[p]<<"/"<<item.second<<", quorum=2 => "
      <<(reachable[p]>=2?"available":"below quorum")<<", version skew="<<skew<<"\n";}
 return 0;
}
