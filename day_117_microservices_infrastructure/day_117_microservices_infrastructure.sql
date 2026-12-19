-- Day 117: Microservices Infrastructure | service registry and gateway routes
BEGIN;
CREATE TABLE IF NOT EXISTS day117_service_instances(
 instance_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 service_name TEXT NOT NULL,endpoint TEXT NOT NULL,route_prefix TEXT NOT NULL,
 version TEXT NOT NULL,availability_zone TEXT NOT NULL,
 health_state TEXT NOT NULL CHECK(health_state IN('HEALTHY','UNHEALTHY','DRAINING')),
 registered_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),UNIQUE(service_name,endpoint)
);
INSERT INTO day117_service_instances(service_name,endpoint,route_prefix,version,availability_zone,health_state) VALUES
('orders-service','http://orders-1:8080','/orders','2.4.1','zone-a','HEALTHY'),
('orders-service','http://orders-2:8080','/orders','2.4.1','zone-b','HEALTHY'),
('payments-service','http://payments-1:8080','/payments','3.1.0','zone-a','HEALTHY'),
('payments-service','http://payments-2:8080','/payments','3.1.0','zone-b','UNHEALTHY'),
('inventory-service','http://inventory-1:8080','/inventory','1.8.2','zone-a','HEALTHY'),
('inventory-service','http://inventory-2:8080','/inventory','1.8.2','zone-b','HEALTHY'),
('inventory-service','http://inventory-3:8080','/inventory','1.8.2','zone-c','HEALTHY'),
('identity-service','http://identity-1:8080','/identity','2.0.0','zone-a','HEALTHY'),
('identity-service','http://identity-2:8080','/identity','2.0.0','zone-b','HEALTHY');
CREATE INDEX IF NOT EXISTS idx_day117_registry_lookup ON day117_service_instances(service_name,health_state);
CREATE OR REPLACE VIEW day117_service_health AS
SELECT service_name,route_prefix,COUNT(*) AS registered_instances,
 COUNT(*) FILTER(WHERE health_state='HEALTHY') AS healthy_instances,
 CASE WHEN COUNT(*) FILTER(WHERE health_state='HEALTHY')>=2 THEN 'ROUTE_READY' ELSE 'DEGRADED' END AS routing_state
FROM day117_service_instances GROUP BY service_name,route_prefix;
SELECT * FROM day117_service_health ORDER BY service_name;
SELECT route_prefix,service_name,endpoint,version,availability_zone
FROM day117_service_instances WHERE health_state='HEALTHY' ORDER BY route_prefix,endpoint;
COMMIT;