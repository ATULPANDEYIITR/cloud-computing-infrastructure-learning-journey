/*
 * Day 112: Site Reliability Engineering
 * Use service-level indicators and objectives to measure reliability, calculate error budgets over a rolling window, and connect reliability evidence to incident and release decisions.
 * C++17 topic implementation using deterministic training data.
 * Compile: g++ -std=c++17 -O2 -Wall -Wextra day_112_site_reliability_engineering.cpp -o day112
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
 cout<<"DAY 112 | Site Reliability Engineering\n"<<"Use service-level indicators and objectives to measure reliability, calculate error budgets over a rolling window, and connect reliability evidence to incident and release decisions."<<"\n\n";
 struct SLO{string service;double good,total,target;};
 vector<SLO> services={{"public-api",99910,100000,99.9},
{"checkout",99820,100000,99.9},
{"payments",99995,100000,99.95},
{"latency-objective",99500,100000,99}};
 for(const auto&s:services){if(s.total<=0||s.good<0||s.good>s.total)throw runtime_error("Invalid request counts");
  double sli=100.0*s.good/s.total,allowed=s.total*(1.0-s.target/100.0),used=s.total-s.good,remaining=allowed-used;
  cout<<s.service<<": SLI="<<fixed<<setprecision(4)<<sli<<"%, target="<<s.target<<"%\n";
  cout<<"  allowed bad="<<allowed<<", observed bad="<<used<<", budget remaining="<<remaining
      <<" => "<<(sli>=s.target?"MET":"MISSED")<<"\n";}
 return 0;
}
