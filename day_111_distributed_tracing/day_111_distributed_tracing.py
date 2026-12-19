#!/usr/bin/env python3
"""Day 111: Distributed Tracing. Sample span analysis; no telemetry backend required."""
import json, math, sys
DATA=json.loads(r'''{"day":111,"title":"Distributed Tracing","objective":"Represent one request as a trace of related spans, validate parent-child context, and identify the slow service operation that contributes most to end-to-end latency.","records":[{"name":"http-server","span_id":"sp-001","parent_id":null,"service":"api-gateway","observed":420,"threshold":250,"status":"WARNING","detail":"Root span covers the full request."},{"name":"orders-handler","span_id":"sp-002","parent_id":"sp-001","service":"orders","observed":160,"threshold":150,"status":"WARNING","detail":"Order orchestration is a major child operation."},{"name":"inventory-query","span_id":"sp-003","parent_id":"sp-002","service":"inventory","observed":45,"threshold":100,"status":"PASS","detail":"Inventory query is within its span budget."},{"name":"payment-provider-call","span_id":"sp-004","parent_id":"sp-001","service":"payments","observed":230,"threshold":200,"status":"WARNING","detail":"External payment call is the slowest child span."},{"name":"cache-read","span_id":"sp-005","parent_id":"sp-002","service":"redis","observed":12,"threshold":50,"status":"PASS","detail":"Cache lookup completed quickly."}]}''')
def validate(rows):
    ids=set()
    for row in rows:
        if not row.get("span_id") or row["span_id"] in ids:
            raise ValueError("Span identifiers must be unique and non-empty.")
        ids.add(row["span_id"])
        if not isinstance(row["observed"],(int,float)) or not math.isfinite(row["observed"]) or row["observed"]<0:
            raise ValueError("Span duration must be a finite non-negative number.")
def analyze(rows):
    ids={row["span_id"] for row in rows}
    orphans=[row["span_id"] for row in rows if row["parent_id"] is not None and row["parent_id"] not in ids]
    slow=[row for row in rows if row["observed"]>row["threshold"]]
    return {"span_count":len(rows),"orphan_spans":orphans,
            "slow_spans":[{"service":r["service"],"span":r["name"],"duration_ms":r["observed"]} for r in slow],
            "slowest_span":max(rows,key=lambda r:r["observed"])["name"],
            "max_span_duration_ms":max(r["observed"] for r in rows)}
def main():
    try:
        rows=DATA["records"]; validate(rows); result=analyze(rows)
        print("DAY 111 | "+DATA["title"]); print(DATA["objective"])
        print(json.dumps(result,indent=2))
        print("\nEvidence:")
        for row in rows: print(f'- {row["service"]}.{row["name"]} [{row["status"]}] {row["detail"]}')
    except (KeyError,TypeError,ValueError) as exc:
        print("Tracing analysis error:",exc,file=sys.stderr); return 2
    return 0
if __name__=="__main__": raise SystemExit(main())
