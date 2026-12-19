-- Day 114: Fault Tolerance | retries, circuit-breaker events and bulkhead simulation
BEGIN;
CREATE TABLE IF NOT EXISTS day114_resilience_calls(
 call_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,dependency_name TEXT NOT NULL,
 request_key TEXT NOT NULL,attempt_no INTEGER NOT NULL CHECK(attempt_no>0),
 outcome TEXT NOT NULL CHECK(outcome IN('SUCCESS','TIMEOUT','ERROR','REJECTED')),
 latency_ms INTEGER NOT NULL CHECK(latency_ms>=0),recorded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
 UNIQUE(dependency_name,request_key,attempt_no)
);
INSERT INTO day114_resilience_calls(dependency_name,request_key,attempt_no,outcome,latency_ms) VALUES
('payment-provider','req-1',1,'SUCCESS',90),('payment-provider','req-2',1,'TIMEOUT',1500),
('payment-provider','req-2',2,'TIMEOUT',1500),('payment-provider','req-3',1,'ERROR',1400),
('email-provider','req-4',1,'TIMEOUT',1200),('email-provider','req-4',2,'SUCCESS',110);
CREATE INDEX IF NOT EXISTS idx_day114_calls_dependency_time ON day114_resilience_calls(dependency_name,recorded_at DESC);
SELECT dependency_name,request_key,COUNT(*) AS attempts,
 COUNT(*) FILTER(WHERE outcome='SUCCESS') AS successful_attempts,
 MAX(latency_ms) AS maximum_latency_ms
FROM day114_resilience_calls GROUP BY dependency_name,request_key ORDER BY dependency_name,request_key;
SELECT dependency_name,COUNT(*) FILTER(WHERE outcome<>'SUCCESS') AS failed_attempts,
 COUNT(*) AS total_attempts
FROM day114_resilience_calls GROUP BY dependency_name;
-- Retrying a non-idempotent operation can duplicate a charge or write.
-- Use idempotency keys, bounded attempts, timeout budgets, and jittered backoff.
COMMIT;