#!/usr/bin/env python3
"""Day 113: High Availability Architecture. Multi-zone capacity simulator."""
import json, math, sys
DATA=json.loads(r'''{"day":113,"title":"High Availability Architecture","demand":180,"objective":"Model a multi-zone application with redundant nodes, compare healthy capacity against demand, and demonstrate why spreading workloads across independent failure zones reduces single points of failure.","records":[{"name":"api-node-a1","zone":"zone-a","capacity":80,"healthy":true,"observed":80,"status":"HEALTHY","detail":"Healthy API node in availability zone A."},{"name":"api-node-a2","zone":"zone-a","capacity":80,"healthy":false,"observed":80,"status":"UNAVAILABLE","detail":"Unavailable node must not receive traffic."},{"name":"api-node-b1","zone":"zone-b","capacity":80,"healthy":true,"observed":80,"status":"HEALTHY","detail":"Healthy API node in availability zone B."},{"name":"api-node-c1","zone":"zone-c","capacity":80,"healthy":true,"observed":80,"status":"HEALTHY","detail":"Healthy API node in availability zone C."}]}''')
def validate(rows):
    names=set()
    for row in rows:
        if not row.get("name") or row["name"] in names: raise ValueError("Node names must be unique.")
        names.add(row["name"])
        if not isinstance(row["capacity"],int) or row["capacity"]<0: raise ValueError("Capacity must be a non-negative integer.")
        if not isinstance(row["healthy"],bool): raise ValueError("Health state must be boolean.")
def analyze(data):
    rows=data["records"]; healthy=[row for row in rows if row["healthy"]]
    capacity=sum(row["capacity"] for row in healthy)
    zones=sorted({row["zone"] for row in healthy})
    return {"total_nodes":len(rows),"healthy_nodes":len(healthy),"healthy_zones":zones,
            "available_capacity":capacity,"demand":data["demand"],
            "capacity_headroom":capacity-data["demand"],
            "demand_can_be_served":capacity>=data["demand"]}
def main():
    try:
        validate(DATA["records"]); result=analyze(DATA)
        print(f'DAY {DATA["day"]} | {DATA["title"]}'); print(DATA["objective"])
        print(json.dumps(result,indent=2))
        print("\nNode evidence:")
        for row in DATA["records"]: print(f'- {row["name"]} [{row["status"]}] zone={row["zone"]} capacity={row["capacity"]}: {row["detail"]}')
    except (KeyError,TypeError,ValueError) as exc:
        print("Availability analysis error:",exc,file=sys.stderr); return 2
    return 0
if __name__=="__main__": raise SystemExit(main())
