/* Day 120: Extreme Advanced Cloud Infrastructure Capstone | C++17 sample data analyzer.
   Compile: g++ -std=c++17 -O2 -Wall -Wextra day_120_extreme_advanced_cloud_infrastructure_capstone.cpp -o day120 */
#include <iostream>
#include <map>
#include <set>
#include <string>
#include <vector>
struct Record{std::string name,group;double observed,threshold;std::string status,detail;};
int main(){const std::vector<Record> rows={{"network-foundation","platform",98,90,"PASS","Private networking, segmentation, and controlled ingress are defined."},
{"compute-and-kubernetes","platform",92,85,"PASS","Kubernetes nodes are distributed across failure zones with capacity headroom."},
{"storage-and-data","data",88,85,"PASS","Encrypted storage, database replication, backup, and restore procedures are documented."},
{"infrastructure-as-code","automation",94,85,"PASS","Terraform modules and Ansible configuration are versioned and repeatable."},
{"ci-cd-and-supply-chain","delivery",90,85,"PASS","Build, tests, image scan, signing, and environment gates are represented."},
{"identity-and-security","security",86,90,"WARNING","Least privilege and encryption are present; key rotation evidence needs improvement."},
{"observability-and-sre","operations",84,80,"PASS","Metrics, logs, traces, alert routes, and SLO dashboards are connected."},
{"disaster-recovery","resilience",76,85,"WARNING","Backups exist; multi-region recovery exercise evidence is below target."},
{"finops-governance","governance",91,80,"PASS","Budgets, owner tags, allocation, and rightsizing reviews are defined."}};
 std::set<std::string> ids;std::map<std::string,int> groups;int warnings=0,failures=0;double sum=0;
 for(const auto& r:rows){if(r.name.empty()||!ids.insert(r.name).second){std::cerr<<"Duplicate record\n";return 2;}groups[r.group]++;sum+=r.observed;
  if(r.status=="FAIL"||r.status=="ERROR"||r.status=="DEAD_LETTER"||r.status=="DEGRADED")failures++;
  if(r.status=="WARNING"||r.status=="WARN")warnings++;}
 std::cout<<"DAY 120 | Extreme Advanced Cloud Infrastructure Capstone\n"<<"Design and assess an enterprise-grade cloud platform that combines secure multi-region infrastructure, Kubernetes, infrastructure as code, CI/CD, distributed services, event processing, observability, high availability, disaster recovery, and FinOps governance."<<"\n";
 std::cout<<"Records: "<<rows.size()<<" | mean observation: "<<sum/rows.size()<<" | warnings: "<<warnings<<" | issues: "<<failures<<"\n";
 for(const auto& g:groups)std::cout<<g.first<<": "<<g.second<<" records\n";
 for(const auto& r:rows)std::cout<<"- "<<r.name<<" ["<<r.status<<"] "<<r.detail<<"\n";
 std::cout<<"Review state: "<<(failures?"ACTION REQUIRED":warnings?"REVIEW WARNINGS":"REVIEW COMPLETE")<<"\n";
}