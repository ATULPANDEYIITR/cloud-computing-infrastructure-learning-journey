-- Day 111: Distributed Tracing | PostgreSQL span store
BEGIN;
CREATE TABLE IF NOT EXISTS day111_trace_spans(
 span_id TEXT PRIMARY KEY,trace_id TEXT NOT NULL,parent_span_id TEXT,
 service_name TEXT NOT NULL,operation_name TEXT NOT NULL,
 duration_ms NUMERIC(12,3) NOT NULL CHECK(duration_ms>=0),
 status TEXT NOT NULL CHECK(status IN('OK','ERROR')),
 started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),attributes JSONB NOT NULL DEFAULT '{}'::jsonb
);
INSERT INTO day111_trace_spans(span_id,trace_id,parent_span_id,service_name,operation_name,duration_ms,status,attributes) VALUES
('sp-001','trace-111',NULL,'api-gateway','http-server',420,'OK','{"route":"/checkout"}'),
('sp-002','trace-111','sp-001','orders','orders-handler',160,'OK','{"region":"ap-south"}'),
('sp-003','trace-111','sp-002','inventory','inventory-query',45,'OK','{"db":"postgresql"}'),
('sp-004','trace-111','sp-001','payments','payment-provider-call',230,'ERROR','{"peer":"payment-provider"}'),
('sp-005','trace-111','sp-002','redis','cache-read',12,'OK','{"cache_hit":true}');
CREATE INDEX IF NOT EXISTS idx_day111_trace_id ON day111_trace_spans(trace_id);
CREATE INDEX IF NOT EXISTS idx_day111_parent ON day111_trace_spans(parent_span_id);
CREATE INDEX IF NOT EXISTS idx_day111_duration ON day111_trace_spans(duration_ms DESC);
SELECT service_name,operation_name,duration_ms,status FROM day111_trace_spans
WHERE trace_id='trace-111' ORDER BY duration_ms DESC;
SELECT child.span_id,child.parent_span_id FROM day111_trace_spans child
LEFT JOIN day111_trace_spans parent ON parent.span_id=child.parent_span_id
WHERE child.parent_span_id IS NOT NULL AND parent.span_id IS NULL;
SELECT p.service_name AS parent_service,c.service_name AS child_service,c.operation_name,c.duration_ms
FROM day111_trace_spans c JOIN day111_trace_spans p ON p.span_id=c.parent_span_id
WHERE c.trace_id='trace-111';
-- Span durations can overlap; do not sum all spans to claim wall-clock latency.
COMMIT;