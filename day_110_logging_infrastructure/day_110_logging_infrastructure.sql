-- Day 110: Logging Infrastructure | PostgreSQL structured log store
BEGIN;
CREATE TABLE IF NOT EXISTS day110_log_events(
 log_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 occurred_at TIMESTAMPTZ NOT NULL,
 service_name TEXT NOT NULL,
 severity TEXT NOT NULL CHECK(severity IN('DEBUG','INFO','WARN','ERROR','FATAL')),
 correlation_id TEXT NOT NULL,
 message TEXT NOT NULL,
 attributes JSONB NOT NULL DEFAULT '{}'::jsonb,
 ingested_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
INSERT INTO day110_log_events(occurred_at,service_name,severity,correlation_id,message,attributes) VALUES
(NOW()-INTERVAL '5 minutes','api-gateway','INFO','corr-7f21','Request accepted; sensitive fields omitted.','{"route":"/orders","method":"GET"}'),
(NOW()-INTERVAL '4 minutes','orders','WARN','corr-7f21','Database request retried after transient timeout.','{"retry_count":1}'),
(NOW()-INTERVAL '3 minutes','payments','ERROR','corr-7f21','Payment provider timed out; token=[REDACTED].','{"timeout_ms":1500}'),
(NOW()-INTERVAL '2 minutes','inventory','INFO','corr-91a0','Readiness probe succeeded.','{"probe":"readiness"}'),
(NOW()-INTERVAL '1 minute','event-consumer','INFO','corr-45b2','Consumer recovered after broker reconnect.','{"reconnect_count":1}');
CREATE INDEX IF NOT EXISTS idx_day110_log_time ON day110_log_events(occurred_at DESC);
CREATE INDEX IF NOT EXISTS idx_day110_log_correlation ON day110_log_events(correlation_id);
CREATE INDEX IF NOT EXISTS idx_day110_log_service_level ON day110_log_events(service_name,severity);
-- Reconstruct a distributed request by correlation identifier.
SELECT occurred_at,service_name,severity,message
FROM day110_log_events WHERE correlation_id='corr-7f21' ORDER BY occurred_at;
-- Severity distribution helps distinguish routine information from incidents.
SELECT severity,COUNT(*) AS event_count FROM day110_log_events GROUP BY severity ORDER BY severity;
-- Compare service activity during the sample window.
SELECT service_name,COUNT(*) AS events,
 COUNT(*) FILTER(WHERE severity IN('ERROR','FATAL')) AS error_events
FROM day110_log_events GROUP BY service_name ORDER BY error_events DESC,service_name;
-- Redact tokens, passwords, payment data, and unnecessary personal data at source.
COMMIT;