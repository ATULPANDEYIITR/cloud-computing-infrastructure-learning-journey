"use strict";
/** Day 112: Site Reliability Engineering. Deterministic sample scenario. */
const DATA={"day":112,"slug":"site_reliability_engineering","title":"Site Reliability Engineering","mode":"sre","tools":"Prometheus, Grafana","objective":"Use service-level indicators and objectives to measure reliability, calculate error budgets over a rolling window, and connect reliability evidence to incident and release decisions.","concepts":["SLI, SLO, and SLA differences","availability and latency indicators","measurement windows and eligibility rules","error-budget calculations","burn rate and release risk","incident response and blameless reviews"],"window_days":30,"records":[{"name":"public-api","group":"availability","observed":99910,"threshold":100000,"status":"PASS","detail":"Good requests in the 30-day measurement window.","good_requests":99910,"total_requests":100000,"target_pct":99.9},{"name":"checkout","group":"availability","observed":99820,"threshold":100000,"status":"FAIL","detail":"Observed availability is below the 99.9 percent objective.","good_requests":99820,"total_requests":100000,"target_pct":99.9},{"name":"payments","group":"availability","observed":99995,"threshold":100000,"status":"PASS","detail":"Observed availability exceeds the 99.95 percent objective.","good_requests":99995,"total_requests":100000,"target_pct":99.95},{"name":"latency-objective","group":"latency","observed":99500,"threshold":100000,"status":"PASS","detail":"99.5 percent of requests met the latency target.","good_requests":99500,"total_requests":100000,"target_pct":99}]};
function validate(rows){
 const seen=new Set();
 for(const r of rows){
  if(!r.name||seen.has(r.name))throw new Error("Names must be present and unique.");
  seen.add(r.name);
  if(typeof r.observed!=="number"||!Number.isFinite(r.observed))throw new Error("Invalid observation.");
 }
}
function main(){
 try{
  const rows=DATA.records;validate(rows);
  console.log("DAY 112 | Site Reliability Engineering");console.log(DATA.objective);console.log("-".repeat(68));
  for(const r of rows){
  const {good_requests:good,total_requests:total,target_pct:target}=r;
  if(total<=0||good<0||good>total) throw new Error("Invalid request counts.");
  const sli=100*good/total, allowed=total*(1-target/100), used=total-good;
  console.log(`${r.name}: SLI=${sli.toFixed(4)}% target=${target.toFixed(4)}%`);
  console.log(`  allowed bad events=${allowed.toFixed(2)}; observed bad=${used}; remaining budget=${(allowed-used).toFixed(2)}`);
  console.log("  objective:",sli>=target?"MET":"MISSED");
 }
  console.log("\nEvidence:");for(const r of rows)console.log("- "+r.name+" ["+r.status+"] "+r.detail);
 }catch(e){console.error("Validation or analysis error:",e.message);process.exitCode=2;}
}
main();
