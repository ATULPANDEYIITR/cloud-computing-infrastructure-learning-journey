-- Day 112: SRE | SLI, SLO, and error-budget calculations
BEGIN;
CREATE TABLE IF NOT EXISTS day112_slo_windows(
 id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,service_name TEXT NOT NULL,
 window_days INTEGER NOT NULL CHECK(window_days>0),
 good_events BIGINT NOT NULL CHECK(good_events>=0),
 total_events BIGINT NOT NULL CHECK(total_events>0),
 target_pct NUMERIC(7,4) NOT NULL CHECK(target_pct>0 AND target_pct<=100),
 measured_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),CHECK(good_events<=total_events)
);
INSERT INTO day112_slo_windows(service_name,window_days,good_events,total_events,target_pct) VALUES
('public-api',30,99910,100000,99.9),('checkout',30,99820,100000,99.9),
('payments',30,99995,100000,99.95),('latency-objective',30,99500,100000,99.0);
CREATE INDEX IF NOT EXISTS idx_day112_slo_service_time ON day112_slo_windows(service_name,measured_at DESC);
CREATE OR REPLACE VIEW day112_slo_report AS
SELECT service_name,window_days,good_events,total_events,target_pct,
 ROUND(100.0*good_events/total_events,5) AS sli_pct,
 ROUND(total_events*(1-target_pct/100.0),2) AS allowed_bad_events,
 total_events-good_events AS observed_bad_events,
 ROUND(total_events*(1-target_pct/100.0)-(total_events-good_events),2) AS remaining_error_budget,
 (100.0*good_events/total_events>=target_pct) AS objective_met
FROM day112_slo_windows;
SELECT * FROM day112_slo_report ORDER BY objective_met,service_name;
SELECT service_name,remaining_error_budget,
 CASE WHEN remaining_error_budget<0 THEN 'EXHAUSTED' ELSE 'AVAILABLE' END AS budget_state
FROM day112_slo_report;
-- Define eligibility and measurement windows consistently. Do not manipulate denominators.
COMMIT;