#!/usr/bin/env python3
"""Day 112: Site Reliability Engineering. SLI and error-budget calculator."""
import json, math, sys
DATA=json.loads(r'''{"day":112,"title":"Site Reliability Engineering","window_days":30,"objective":"Use service-level indicators and objectives to measure reliability, calculate error budgets over a rolling window, and connect reliability evidence to incident and release decisions.","records":[{"name":"public-api","good_requests":99910,"total_requests":100000,"target_pct":99.9,"status":"PASS","detail":"Good requests in the 30-day measurement window."},{"name":"checkout","good_requests":99820,"total_requests":100000,"target_pct":99.9,"status":"FAIL","detail":"Observed availability is below the 99.9 percent objective."},{"name":"payments","good_requests":99995,"total_requests":100000,"target_pct":99.95,"status":"PASS","detail":"Observed availability exceeds the 99.95 percent objective."},{"name":"latency-objective","good_requests":99500,"total_requests":100000,"target_pct":99.0,"status":"PASS","detail":"99.5 percent of requests met the latency target."}]}''')
def validate(rows):
    names=set()
    for row in rows:
        if not row.get("name") or row["name"] in names: raise ValueError("Service names must be unique.")
        names.add(row["name"])
        total,good,target=row["total_requests"],row["good_requests"],row["target_pct"]
        if not isinstance(total,int) or total<=0 or not isinstance(good,int) or good<0 or good>total:
            raise ValueError(f'{row["name"]}: invalid good/total request counts.')
        if not isinstance(target,(int,float)) or not 0<target<=100: raise ValueError("SLO target must be between 0 and 100.")
def analyze(rows):
    results=[]
    for row in rows:
        good,total,target=row["good_requests"],row["total_requests"],row["target_pct"]
        sli=100.0*good/total
        allowed_bad=total*(1.0-target/100.0)
        observed_bad=total-good
        remaining=allowed_bad-observed_bad
        results.append({"service":row["name"],"sli_pct":round(sli,5),"target_pct":target,
                        "allowed_bad_events":round(allowed_bad,2),"observed_bad_events":observed_bad,
                        "remaining_error_budget":round(remaining,2),"objective_met":sli>=target})
    return results
def main():
    try:
        rows=DATA["records"]; validate(rows)
        print(f'DAY {DATA["day"]} | {DATA["title"]}')
        print("Measurement window:",DATA["window_days"],"days")
        print(DATA["objective"])
        for result in analyze(rows): print(json.dumps(result,sort_keys=True))
        print("\nEvidence:")
        for row in rows: print(f'- {row["name"]} [{row["status"]}] {row["detail"]}')
    except (KeyError,TypeError,ValueError) as exc:
        print("SRE analysis error:",exc,file=sys.stderr); return 2
    return 0
if __name__=="__main__": raise SystemExit(main())
