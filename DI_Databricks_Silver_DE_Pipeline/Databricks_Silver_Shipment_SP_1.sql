-- _____________________________________________
-- ## *Author*: AAVA
-- ## *Description*: Silver pipeline (stored procedure) loading workspace.bronze.bz_shipment into workspace.silver.sl_shipment (Jira KAN-5).
-- ## *Version*: 1
-- _____________________________________________
-- Changes vs previous logic:
--   * adds delivery_status (from shipment_state) and carrier_code (from carrier_id)
--   * keeps the LATEST record per shipment_id by last_updated_ts (previously the first record)
--
-- PREREQUISITES
--   1. Run DI_Databricks_Silver_Model_Physical/Databricks_Silver_Shipment_Model_Physical_1.sql first.
--   2. The column lists below contain only the columns named in KAN-5. INSERT OVERWRITE replaces the
--      table contents, so EVERY existing sl_shipment column must be listed in both the INSERT column
--      list and the SELECT list (pass-through) before this is deployed; otherwise omitted columns are
--      overwritten with NULL. See "Assumptions and Open Items" in the data mapping document.
--   3. Requires Databricks Runtime / SQL warehouse that supports SQL stored procedures (Unity Catalog).

CREATE OR REPLACE PROCEDURE workspace.silver.sp_load_sl_shipment()
LANGUAGE SQL
SQL SECURITY INVOKER
COMMENT 'Bronze to Silver load for sl_shipment: latest record per shipment_id, delivery_status, carrier_code'
AS BEGIN
  -- Idempotent full reload; table, schema and grants are preserved (no DROP / CREATE).
  INSERT OVERWRITE workspace.silver.sl_shipment (
    shipment_id,
    shipment_state,
    carrier_id,
    last_updated_ts,
    delivery_status,
    carrier_code
  )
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
        PARTITION BY shipment_id
        ORDER BY last_updated_ts DESC NULLS LAST
      ) AS rn
    FROM workspace.bronze.bz_shipment b
  )
  WHERE rn = 1;
END;

-- Execute:
-- CALL workspace.silver.sp_load_sl_shipment();
