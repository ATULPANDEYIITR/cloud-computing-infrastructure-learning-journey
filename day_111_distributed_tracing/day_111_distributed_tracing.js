"use strict";
/** Day 111: Distributed Tracing. Deterministic sample scenario. */
const DATA={"day":111,"slug":"distributed_tracing","title":"Distributed Tracing","mode":"tracing","tools":"OpenTelemetry, Jaeger","objective":"Represent one request as a trace of related spans, validate parent-child context, and identify the slow service operation that contributes most to end-to-end latency.","concepts":["trace IDs and span IDs","parent-child span relationships","context propagation across HTTP and messaging","span attributes and events","service dependency graphs","latency decomposition and sampling"],"records":[{"name":"http-server","group":"root","observed":420,"threshold":250,"status":"WARNING","detail":"Root span covers the full request.","span_id":"sp-001","parent_id":null,"service":"api-gateway"},{"name":"orders-handler","group":"sp-001","observed":160,"threshold":150,"status":"WARNING","detail":"Order orchestration is a major child operation.","span_id":"sp-002","parent_id":"sp-001","service":"orders"},{"name":"inventory-query","group":"sp-002","observed":45,"threshold":100,"status":"PASS","detail":"Inventory database query is within its span budget.","span_id":"sp-003","parent_id":"sp-002","service":"inventory"},{"name":"payment-provider-call","group":"sp-001","observed":230,"threshold":200,"status":"WARNING","detail":"External payment call is the slowest child span.","span_id":"sp-004","parent_id":"sp-001","service":"payments"},{"name":"cache-read","group":"sp-002","observed":12,"threshold":50,"status":"PASS","detail":"Cache lookup completed quickly.","span_id":"sp-005","parent_id":"sp-002","service":"redis"}]};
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
  console.log("DAY 111 | Distributed Tracing");console.log(DATA.objective);console.log("-".repeat(68));
  const ids=new Set(rows.map(r=>r.span_id));
 const orphan=rows.filter(r=>r.parent_id&&!ids.has(r.parent_id));
 const slow=rows.filter(r=>r.observed>r.threshold).sort((a,b)=>b.observed-a.observed);
 console.log("Spans:",rows.length,"| orphan spans:",orphan.map(x=>x.name));
 console.log("Slow spans:"); for(const r of slow) console.log(`  ${r.service}.${r.name}: ${r.observed} ms`);
 console.log("Slowest span:",[...rows].sort((a,b)=>b.observed-a.observed)[0].name);
  console.log("\nEvidence:");for(const r of rows)console.log("- "+r.name+" ["+r.status+"] "+r.detail);
 }catch(e){console.error("Validation or analysis error:",e.message);process.exitCode=2;}
}
main();
