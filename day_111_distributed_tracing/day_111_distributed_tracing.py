#!/usr/bin/env python3
"""Day 111: Distributed Tracing. Sample-data analysis, not a live cloud integration."""
import json, math, sys
DATA=json.loads(r'''{"day":111,"slug":"distributed_tracing","title":"Distributed Tracing","mode":"tracing","tools":"OpenTelemetry, Jaeger","objective":"Represent one request as a trace of related spans, validate parent-child context, and identify the slow service operation that contributes most to end-to-end latency.","concepts":["trace IDs and span IDs","parent-child span relationships","context propagation across HTTP and messaging","span attributes and events","service dependency graphs","latency decomposition and sampling"],"records":[{"name":"http-server","group":"root","observed":420,"threshold":250,"status":"WARNING","detail":"Root span covers the full request.","span_id":"sp-001","parent_id":null,"service":"api-gateway"},{"name":"orders-handler","group":"sp-001","observed":160,"threshold":150,"status":"WARNING","detail":"Order orchestration is a major child operation.","span_id":"sp-002","parent_id":"sp-001","service":"orders"},{"name":"inventory-query","group":"sp-002","observed":45,"threshold":100,"status":"PASS","detail":"Inventory database query is within its span budget.","span_id":"sp-003","parent_id":"sp-002","service":"inventory"},{"name":"payment-provider-call","group":"sp-001","observed":230,"threshold":200,"status":"WARNING","detail":"External payment call is the slowest child span.","span_id":"sp-004","parent_id":"sp-001","service":"payments"},{"name":"cache-read","group":"sp-002","observed":12,"threshold":50,"status":"PASS","detail":"Cache lookup completed quickly.","span_id":"sp-005","parent_id":"sp-002","service":"redis"}]}''')

def validate(rows):
    seen=set()
    for row in rows:
        if not row.get("name") or row["name"] in seen: raise ValueError("Names must be unique.")
        seen.add(row["name"])
        if not isinstance(row.get("observed"),(int,float)) or not math.isfinite(row["observed"]):
            raise ValueError("Observed measurements must be finite numbers.")

def main():
    try:
        rows=DATA["records"]; validate(rows)
        print(f'DAY {s.day:03d} | {s.title}')
        print(DATA["objective"]); print("-"*68)
        ids={r["span_id"] for r in rows}; orphan=[]; slow=[]
    for row in rows:
        if row.get("parent_id") and row["parent_id"] not in ids: orphan.append(row["name"])
        if row["observed"] > row["threshold"]: slow.append(row)
    print("Spans:",len(rows),"| orphan spans:",orphan)
    print("Slow spans:")
    for row in sorted(slow,key=lambda x:x["observed"],reverse=True):
        print(f'  {row["service"]}.{row["name"]}: {row["observed"]} ms')
    print("Slowest span:",max(rows,key=lambda x:x["observed"])["name"])
        print("\nEvidence:")
        for row in rows: print(f'- {row["name"]} [{row["status"]}] {row["detail"]}')
    except (KeyError,TypeError,ValueError) as exc:
        print("Validation or analysis error:",exc,file=sys.stderr); return 2
    return 0
if __name__=="__main__": raise SystemExit(main())
