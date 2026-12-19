#!/usr/bin/env python3
"""Day 113: High Availability Architecture. Sample-data analysis, not a live cloud integration."""
import json, math, sys
DATA=json.loads(r'''{"day":113,"slug":"high_availability_architecture","title":"High Availability Architecture","mode":"ha","tools":"AWS Architecture Concepts","objective":"Model a multi-zone application with redundant nodes, compare healthy capacity against demand, and demonstrate why spreading workloads across independent failure zones reduces single points of failure.","concepts":["availability and failure domains","multi-zone redundancy","health checks and traffic routing","capacity headroom and N+1 design","replication and failover","recovery testing and dependency risk"],"demand":180,"records":[{"name":"api-node-a1","group":"zone-a","observed":80,"threshold":1,"status":"HEALTHY","detail":"Healthy API node in availability zone A.","zone":"zone-a","capacity":80,"healthy":true},{"name":"api-node-a2","group":"zone-a","observed":80,"threshold":1,"status":"UNAVAILABLE","detail":"Node is unavailable and must not receive traffic.","zone":"zone-a","capacity":80,"healthy":false},{"name":"api-node-b1","group":"zone-b","observed":80,"threshold":1,"status":"HEALTHY","detail":"Healthy API node in availability zone B.","zone":"zone-b","capacity":80,"healthy":true},{"name":"api-node-c1","group":"zone-c","observed":80,"threshold":1,"status":"HEALTHY","detail":"Healthy API node in availability zone C.","zone":"zone-c","capacity":80,"healthy":true}]}''')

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
        healthy=[r for r in rows if r["healthy"]]
    capacity=sum(r["capacity"] for r in healthy)
    zones=sorted({r["zone"] for r in healthy})
    demand=DATA["demand"]
    print("Healthy nodes:",len(healthy),"of",len(rows))
    print("Healthy zones:",", ".join(zones))
    print("Available capacity:",capacity,"| demand:",demand)
    print("Capacity headroom:",capacity-demand)
    print("Demand can be served:",capacity>=demand)
    for row in rows: print(f'  {row["name"]} [{row["zone"]}] {row["status"]}: capacity={row["capacity"]}')
        print("\nEvidence:")
        for row in rows: print(f'- {row["name"]} [{row["status"]}] {row["detail"]}')
    except (KeyError,TypeError,ValueError) as exc:
        print("Validation or analysis error:",exc,file=sys.stderr); return 2
    return 0
if __name__=="__main__": raise SystemExit(main())
