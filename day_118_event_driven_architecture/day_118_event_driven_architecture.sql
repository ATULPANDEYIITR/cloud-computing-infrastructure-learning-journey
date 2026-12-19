-- Day 118: Event-Driven Architecture | message delivery and dead-letter tracking
BEGIN;
CREATE TABLE IF NOT EXISTS day118_event_deliveries(
 delivery_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,event_key TEXT NOT NULL UNIQUE,
 topic_name TEXT NOT NULL,producer_service TEXT NOT NULL,consumer_group TEXT NOT NULL,
 attempts INTEGER NOT NULL CHECK(attempts>0),max_attempts INTEGER NOT NULL CHECK(max_attempts>0),
 delivery_status TEXT NOT NULL CHECK(delivery_status IN('PUBLISHED','DELIVERED','RETRYING','DEAD_LETTER')),
 published_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),acknowledged_at TIMESTAMPTZ,
 CHECK(attempts<=max_attempts OR delivery_status='DEAD_LETTER')
);
INSERT INTO day118_event_deliveries(event_key,topic_name,producer_service,consumer_group,attempts,max_attempts,delivery_status,acknowledged_at) VALUES
('order-created-1001','orders.events','orders-service','billing',1,3,'DELIVERED',NOW()),
('payment-authorized-2001','payments.events','payments-service','orders',2,3,'DELIVERED',NOW()),
('shipment-requested-3001','shipping.events','orders-service','shipping',4,3,'DEAD_LETTER',NULL),
('inventory-adjusted-4001','inventory.events','inventory-service','analytics',1,3,'DELIVERED',NOW()),
('invoice-generated-5001','billing.events','billing-service','email',1,3,'DELIVERED',NOW());
CREATE INDEX IF NOT EXISTS idx_day118_topic_status ON day118_event_deliveries(topic_name,delivery_status);
SELECT delivery_status,COUNT(*) AS events FROM day118_event_deliveries GROUP BY delivery_status ORDER BY delivery_status;
SELECT event_key,topic_name,attempts,max_attempts,delivery_status
FROM day118_event_deliveries WHERE delivery_status IN('RETRYING','DEAD_LETTER') ORDER BY published_at;
-- Consumers should acknowledge only after durable processing and should be idempotent.
COMMIT;