"use strict";
/** Day 113: High Availability Architecture. Deterministic sample scenario. */
const DATA={"day":113,"slug":"high_availability_architecture","title":"High Availability Architecture","mode":"ha","tools":"AWS Architecture Concepts","objective":"Model a multi-zone application with redundant nodes, compare healthy capacity against demand, and demonstrate why spreading workloads across independent failure zones reduces single points of failure.","concepts":["availability and failure domains","multi-zone redundancy","health checks and traffic routing","capacity headroom and N+1 design","replication and failover","recovery testing and dependency risk"],"demand":180,"records":[{"name":"api-node-a1","group":"zone-a","observed":80,"threshold":1,"status":"HEALTHY","detail":"Healthy API node in availability zone A.","zone":"zone-a","capacity":80,"healthy":true},{"name":"api-node-a2","group":"zone-a","observed":80,"threshold":1,"status":"UNAVAILABLE","detail":"Node is unavailable and must not receive traffic.","zone":"zone-a","capacity":80,"healthy":false},{"name":"api-node-b1","group":"zone-b","observed":80,"threshold":1,"status":"HEALTHY","detail":"Healthy API node in availability zone B.","zone":"zone-b","capacity":80,"healthy":true},{"name":"api-node-c1","group":"zone-c","observed":80,"threshold":1,"status":"HEALTHY","detail":"Healthy API node in availability zone C.","zone":"zone-c","capacity":80,"healthy":true}]};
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
  console.log("DAY 113 | High Availability Architecture");console.log(DATA.objective);console.log("-".repeat(68));
  const healthy=rows.filter(r=>r.healthy);
 const capacity=healthy.reduce((sum,r)=>sum+r.capacity,0);
 const zones=[...new Set(healthy.map(r=>r.zone))].sort();
 console.log("Healthy nodes:",healthy.length,"of",rows.length);
 console.log("Healthy zones:",zones.join(", "));
 console.log("Available capacity:",capacity,"| demand:",DATA.demand);
 console.log("Capacity headroom:",capacity-DATA.demand,"| demand served:",capacity>=DATA.demand);
 for(const r of rows) console.log(`  ${r.name} [${r.zone}] ${r.status}: capacity=${r.capacity}`);
  console.log("\nEvidence:");for(const r of rows)console.log("- "+r.name+" ["+r.status+"] "+r.detail);
 }catch(e){console.error("Validation or analysis error:",e.message);process.exitCode=2;}
}
main();
