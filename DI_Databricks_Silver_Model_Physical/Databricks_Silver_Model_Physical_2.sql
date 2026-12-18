-- _____________________________________________
-- Author: AAVA
-- Created on:
-- Description: Physical Silver model change for workspace.silver.sl_shipment (Jira KAN-4).
--              Additive, backward-compatible schema evolution only: adds delivery_status and carrier_code.
--              The table is NOT dropped or recreated; no existing column is dropped, renamed or retyped.
-- Version: 2
-- Updated on:
-- _____________________________________________

-- Environment: Databricks, catalog `workspace`, schema `silver`.

-- 1. Add new columns (existing rows get NULL until the Silver pipeline is re-run and back-fills them).
--    Run once; ADD COLUMNS fails if a column already exists. The pipeline
--    (Databricks_Silver_Shipment_DE_Pipeline_1.py) performs the same change idempotently via ensure_new_columns().
ALTER TABLE workspace.silver.sl_shipment ADD COLUMNS (
  delivery_status STRING COMMENT 'Delivery status derived from bz_shipment.shipment_state: D=DELIVERED, T=IN_TRANSIT, P=PENDING, X=CANCELLED, other=UNKNOWN',
  carrier_code    STRING COMMENT 'Carrier code derived from bz_shipment.carrier_id: trimmed and upper-cased'
);

-- 2. Re-run the Silver pipeline (Databricks_Silver_Shipment_DE_Pipeline_1.py). It keeps the latest record per
--    shipment_id (ordered by last_updated_ts DESC) and back-fills the new columns for existing rows.

-- 3. Post-load validation (all must pass).
-- 3.1 No duplicate shipment_id (expect 0 rows)
SELECT shipment_id, COUNT(*) AS cnt
FROM workspace.silver.sl_shipment
GROUP BY shipment_id
HAVING COUNT(*) > 1;

-- 3.2 delivery_status populated and within the allowed domain (expect 0 rows)
SELECT *
FROM workspace.silver.sl_shipment
WHERE delivery_status IS NULL
   OR delivery_status NOT IN ('DELIVERED', 'IN_TRANSIT', 'PENDING', 'CANCELLED', 'UNKNOWN');

-- 3.3 carrier_code is trimmed and upper-cased (expect 0 rows)
SELECT *
FROM workspace.silver.sl_shipment
WHERE carrier_code IS NOT NULL
  AND carrier_code <> UPPER(TRIM(carrier_code));

-- 3.4 Latest record per shipment_id retained (expect 0 rows)
SELECT s.shipment_id
FROM workspace.silver.sl_shipment s
JOIN (
  SELECT shipment_id, MAX(last_updated_ts) AS max_ts
  FROM workspace.bronze.bz_shipment
  GROUP BY shipment_id
) b ON b.shipment_id = s.shipment_id
WHERE s.last_updated_ts <> b.max_ts;
