/*
 * Day 108: CI/CD Pipeline Implementation
 * Implement an end-to-end delivery pipeline that validates source code, builds a container image, scans it, publishes an immutable artifact, and deploys only after required quality gates pass.
 * C++17 topic implementation using deterministic training data.
 * Compile: g++ -std=c++17 -O2 -Wall -Wextra day_108_ci_cd_pipeline_implementation.cpp -o day108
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
 cout<<"DAY 108 | CI/CD Pipeline Implementation\n"<<"Implement an end-to-end delivery pipeline that validates source code, builds a container image, scans it, publishes an immutable artifact, and deploys only after required quality gates pass."<<"\n\n";
 struct Stage{string name;int order;string status;vector<string> dependencies;};
 vector<Stage> stages={{"source-validation",1,"PASS",{}},
{"unit-tests",2,"PASS",{"source-validation"}},
{"dependency-audit",3,"PASS",{"unit-tests"}},
{"docker-build",4,"PASS",{"dependency-audit"}},
{"image-scan",5,"PASS",{"docker-build"}},
{"publish-and-deploy-staging",6,"PASS",{"image-scan"}}};
 sort(stages.begin(),stages.end(),[](const auto&a,const auto&b){return a.order<b.order;});
 set<string> completed;vector<string> blocked;
 for(const auto& stage:stages){bool dependenciesMet=all_of(stage.dependencies.begin(),stage.dependencies.end(),[&](const string& d){return completed.count(d)>0;});
  if(dependenciesMet&&stage.status=="PASS"){completed.insert(stage.name);cout<<"PASS  "<<stage.name<<"\n";}
  else{blocked.push_back(stage.name);cout<<"BLOCK "<<stage.name<<"\n";}}
 cout<<"Completed stages: "<<completed.size()<<"/"<<stages.size()<<"\n";
 cout<<"Release gate: "<<(completed.size()==stages.size()?"ALLOWED":"BLOCKED")<<"\n";
 return 0;
}
