-- _____________________________________________
-- Author: AAVA
-- Description: Post-run validation for KAN-6 (workspace.silver.sl_shipment). Every check must return 0 rows / 0.
-- Version: 1
-- _____________________________________________

-- 1. No duplicate shipment_id
SELECT shipment_id, COUNT(*) AS cnt
FROM workspace.silver.sl_shipment
WHERE shipment_id IS NOT NULL
GROUP BY shipment_id
HAVING COUNT(*) > 1;

-- 2. Silver holds the latest Bronze last_updated_ts for every shipment_id
SELECT b.shipment_id, b.max_ts AS bronze_latest_ts, s.last_updated_ts AS silver_ts
FROM (
  SELECT shipment_id, MAX(last_updated_ts) AS max_ts
  FROM workspace.bronze.bz_shipment
  WHERE shipment_id IS NOT NULL
  GROUP BY shipment_id
) AS b
LEFT JOIN workspace.silver.sl_shipment AS s ON s.shipment_id = b.shipment_id
WHERE s.shipment_id IS NULL OR s.last_updated_ts IS DISTINCT FROM b.max_ts;

-- 3. delivery_status is populated and within the allowed domain
SELECT delivery_status, COUNT(*) AS cnt
FROM workspace.silver.sl_shipment
WHERE delivery_status IS NULL
   OR delivery_status NOT IN ('DELIVERED', 'IN_TRANSIT', 'PENDING', 'CANCELLED', 'UNKNOWN')
GROUP BY delivery_status;

-- 4. delivery_status agrees with the Bronze shipment_state mapping
SELECT s.shipment_id, b.shipment_state, s.delivery_status
FROM workspace.silver.sl_shipment AS s
JOIN workspace.bronze.bz_shipment AS b
  ON b.shipment_id = s.shipment_id AND b.last_updated_ts = s.last_updated_ts
WHERE s.delivery_status IS DISTINCT FROM CASE b.shipment_state
    WHEN 'D' THEN 'DELIVERED' WHEN 'T' THEN 'IN_TRANSIT'
    WHEN 'P' THEN 'PENDING' WHEN 'X' THEN 'CANCELLED' ELSE 'UNKNOWN' END;

-- 5. carrier_code is trimmed and upper-case
SELECT shipment_id, carrier_code
FROM workspace.silver.sl_shipment
WHERE carrier_code IS DISTINCT FROM UPPER(TRIM(carrier_code));

-- 6. No existing column dropped or renamed (compare with the column list captured before deployment)
SELECT column_name, data_type
FROM workspace.information_schema.columns
WHERE table_schema = 'silver' AND table_name = 'sl_shipment'
ORDER BY ordinal_position;
