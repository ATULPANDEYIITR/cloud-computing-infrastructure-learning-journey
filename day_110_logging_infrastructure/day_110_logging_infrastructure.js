"use strict";
/** Day 110: Logging Infrastructure. Structured log correlation simulator. */
const DATA={
    "day": 110,
    "slug": "logging_infrastructure",
    "title": "Logging Infrastructure",
    "mode": "logging",
    "tools": "ELK Stack Concepts",
    "objective": "Design a structured logging workflow that aggregates events from distributed services, correlates related requests, supports severity-based investigation, and protects sensitive information.",
    "concepts": [
        "structured JSON log records",
        "severity and event taxonomy",
        "centralized collection and indexing",
        "correlation IDs across service boundaries",
        "retention, redaction, and role-based access"
    ],
    "records": [
        {
            "name": "gateway-request",
            "group": "gateway",
            "observed": 1,
            "threshold": 1,
            "status": "INFO",
            "detail": "Request accepted; route=/orders; sensitive fields omitted.",
            "severity": "INFO",
            "correlation_id": "corr-7f21",
            "service": "api-gateway"
        },
        {
            "name": "orders-db-retry",
            "group": "orders",
            "observed": 1,
            "threshold": 1,
            "status": "WARN",
            "detail": "Database request retried once after a transient timeout.",
            "severity": "WARN",
            "correlation_id": "corr-7f21",
            "service": "orders"
        },
        {
            "name": "payment-timeout",
            "group": "payments",
            "observed": 1,
            "threshold": 1,
            "status": "ERROR",
            "detail": "Payment provider exceeded timeout; token=[REDACTED].",
            "severity": "ERROR",
            "correlation_id": "corr-7f21",
            "service": "payments"
        },
        {
            "name": "inventory-health",
            "group": "inventory",
            "observed": 1,
            "threshold": 1,
            "status": "INFO",
            "detail": "Readiness probe succeeded.",
            "severity": "INFO",
            "correlation_id": "corr-91a0",
            "service": "inventory"
        },
        {
            "name": "consumer-recovered",
            "group": "events",
            "observed": 1,
            "threshold": 1,
            "status": "INFO",
            "detail": "Consumer resumed after broker reconnect.",
            "severity": "INFO",
            "correlation_id": "corr-45b2",
            "service": "event-consumer"
        }
    ]
};
const VALID=new Set(["DEBUG","INFO","WARN","ERROR","FATAL"]);
function validate(rows){
 const ids=new Set();
 for(const row of rows){
  if(!row.name||ids.has(row.name)) throw new Error("Log names must be present and unique.");
  ids.add(row.name);
  if(!VALID.has(row.severity)) throw new Error("Invalid severity: "+row.name);
  if(!row.correlation_id) throw new Error("Missing correlation ID: "+row.name);
  if(/password=|secret=|bearer /i.test(row.detail)) throw new Error("Potential credential must be redacted.");
 }
}
function count(rows,key){
 const result={}; for(const row of rows){const value=row[key];result[value]=(result[value]||0)+1;} return result;
}
function main(){
 try{
  validate(DATA.records);
  const levels=count(DATA.records,"severity");
  const services=count(DATA.records,"service");
  const correlation=process.argv.includes("--correlation-id")?
    process.argv[process.argv.indexOf("--correlation-id")+1]:"corr-7f21";
  console.log("DAY 110 | "+DATA.title);
  console.log(DATA.objective);
  console.log("\nSeverity totals:",levels);
  console.log("Events by service:",services);
  console.log("\nCorrelation investigation:",correlation);
  for(const row of DATA.records.filter(x=>x.correlation_id===correlation))
   console.log("- "+row.service+" | "+row.severity+" | "+row.detail);
  console.log("\nPrivacy reminder: redact credentials and unnecessary personal data before ingestion.");
 }catch(error){console.error("Log analysis error:",error.message);process.exitCode=2;}
}
main();
