/*
_____________________________________________
## *Author*: AAVA
## *Created on*: 
## *Description*: Silver pipeline (stored procedure) loading workspace.silver.sl_shipment from workspace.bronze.bz_shipment with delivery_status, carrier_code and latest-record-wins deduplication (KAN-4).
## *Version*: 1
## *Updated on*: 
_____________________________________________
*/

-- Jira: KAN-4 (Update Silver model)
-- Prerequisite: Databricks_Silver_Model_Physical_2.sql (adds delivery_status and carrier_code).
--
-- Behaviour
--   * Deduplication: ONE record per shipment_id, the one with the latest last_updated_ts
--     (previously the first record was retained). NULL last_updated_ts sorts last.
--   * delivery_status: D->DELIVERED, T->IN_TRANSIT, P->PENDING, X->CANCELLED, anything else (incl. NULL)->UNKNOWN.
--   * carrier_code: UPPER(TRIM(carrier_id)).
--   * Load is a MERGE on shipment_id, so the table is never dropped or recreated, existing rows are
--     refreshed/back-filled with the new columns, and re-running the procedure is idempotent.
--   * A newer Silver row is never overwritten by an older Bronze row.
--   * Post-load check fails the run (assert_true) if any shipment_id is duplicated in Silver.
--
-- NOTE: the column list below covers shipment_id, shipment_state, carrier_id and last_updated_ts.
-- If sl_shipment has further existing columns, add them to the source SELECT, the UPDATE SET and
-- the INSERT lists (they are not declared in this repository).

CREATE OR REPLACE PROCEDURE workspace.silver.sp_load_sl_shipment()
LANGUAGE SQL
SQL SECURITY INVOKER
COMMENT 'Bronze-to-Silver load of sl_shipment: delivery_status, carrier_code, latest-record dedup (KAN-4)'
AS
BEGIN
  MERGE INTO workspace.silver.sl_shipment AS t
  USING (
    -- BEGIN:SOURCE_QUERY
    SELECT
      shipment_id,
      shipment_state,
      carrier_id,
      last_updated_ts,
      CASE shipment_state
        WHEN 'D' THEN 'DELIVERED'
        WHEN 'T' THEN 'IN_TRANSIT'
        WHEN 'P' THEN 'PENDING'
        WHEN 'X' THEN 'CANCELLED'
        ELSE 'UNKNOWN'
      END AS delivery_status,
      UPPER(TRIM(carrier_id)) AS carrier_code
    FROM (
      SELECT
        b.*,
        ROW_NUMBER() OVER (
          PARTITION BY b.shipment_id
          ORDER BY b.last_updated_ts DESC NULLS LAST
        ) AS rn
      FROM workspace.bronze.bz_shipment AS b
      WHERE b.shipment_id IS NOT NULL
    ) AS ranked
    WHERE rn = 1
    -- END:SOURCE_QUERY
  ) AS s
  ON t.shipment_id = s.shipment_id
  WHEN MATCHED AND (t.last_updated_ts IS NULL OR s.last_updated_ts >= t.last_updated_ts) THEN UPDATE SET
    t.shipment_state  = s.shipment_state,
    t.carrier_id      = s.carrier_id,
    t.last_updated_ts = s.last_updated_ts,
    t.delivery_status = s.delivery_status,
    t.carrier_code    = s.carrier_code
  WHEN NOT MATCHED THEN INSERT (
    shipment_id, shipment_state, carrier_id, last_updated_ts, delivery_status, carrier_code
  ) VALUES (
    s.shipment_id, s.shipment_state, s.carrier_id, s.last_updated_ts, s.delivery_status, s.carrier_code
  );

  -- Acceptance check: no duplicate shipment_id in Silver
  SELECT assert_true(COUNT(*) = 0, 'sl_shipment contains duplicate shipment_id values')
  FROM (
    SELECT shipment_id
    FROM workspace.silver.sl_shipment
    GROUP BY shipment_id
    HAVING COUNT(*) > 1
  );
END;

-- Execute
CALL workspace.silver.sp_load_sl_shipment();

-- Validation queries (expected results in comments)
-- 1) Duplicates: expect 0 rows
SELECT shipment_id, COUNT(*) AS cnt FROM workspace.silver.sl_shipment GROUP BY shipment_id HAVING COUNT(*) > 1;
-- 2) delivery_status domain: expect only DELIVERED, IN_TRANSIT, PENDING, CANCELLED, UNKNOWN
SELECT delivery_status, COUNT(*) AS cnt FROM workspace.silver.sl_shipment GROUP BY delivery_status;
-- 3) carrier_code is trimmed and upper-cased: expect 0 rows
SELECT shipment_id, carrier_code FROM workspace.silver.sl_shipment
WHERE carrier_code IS NOT NULL AND carrier_code <> UPPER(TRIM(carrier_code));
-- 4) Latest record retained: expect 0 rows
SELECT s.shipment_id FROM workspace.silver.sl_shipment s
JOIN (SELECT shipment_id, MAX(last_updated_ts) AS max_ts FROM workspace.bronze.bz_shipment GROUP BY shipment_id) b
  ON s.shipment_id = b.shipment_id
WHERE s.last_updated_ts <> b.max_ts;
