#!/usr/bin/env python3
"""Day 112: Site Reliability Engineering. Sample-data analysis, not a live cloud integration."""
import json, math, sys
DATA=json.loads(r'''{"day":112,"slug":"site_reliability_engineering","title":"Site Reliability Engineering","mode":"sre","tools":"Prometheus, Grafana","objective":"Use service-level indicators and objectives to measure reliability, calculate error budgets over a rolling window, and connect reliability evidence to incident and release decisions.","concepts":["SLI, SLO, and SLA differences","availability and latency indicators","measurement windows and eligibility rules","error-budget calculations","burn rate and release risk","incident response and blameless reviews"],"window_days":30,"records":[{"name":"public-api","group":"availability","observed":99910,"threshold":100000,"status":"PASS","detail":"Good requests in the 30-day measurement window.","good_requests":99910,"total_requests":100000,"target_pct":99.9},{"name":"checkout","group":"availability","observed":99820,"threshold":100000,"status":"FAIL","detail":"Observed availability is below the 99.9 percent objective.","good_requests":99820,"total_requests":100000,"target_pct":99.9},{"name":"payments","group":"availability","observed":99995,"threshold":100000,"status":"PASS","detail":"Observed availability exceeds the 99.95 percent objective.","good_requests":99995,"total_requests":100000,"target_pct":99.95},{"name":"latency-objective","group":"latency","observed":99500,"threshold":100000,"status":"PASS","detail":"99.5 percent of requests met the latency target.","good_requests":99500,"total_requests":100000,"target_pct":99}]}''')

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
        for row in rows:
        good,total,target=row["good_requests"],row["total_requests"],row["target_pct"]
        if total<=0 or good<0 or good>total: raise ValueError("Invalid request counts")
        sli=100*good/total
        allowed=total*(1-target/100)
        used=total-good
        remaining=allowed-used
        print(f'{row["name"]}: SLI={sli:.4f}% target={target:.4f}%')
        print(f'  allowed bad events={allowed:.2f}; observed bad={used}; remaining budget={remaining:.2f}')
        print("  objective:", "MET" if sli>=target else "MISSED")
        print("\nEvidence:")
        for row in rows: print(f'- {row["name"]} [{row["status"]}] {row["detail"]}')
    except (KeyError,TypeError,ValueError) as exc:
        print("Validation or analysis error:",exc,file=sys.stderr); return 2
    return 0
if __name__=="__main__": raise SystemExit(main())
