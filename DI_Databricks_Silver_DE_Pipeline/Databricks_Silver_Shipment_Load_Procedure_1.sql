-- _____________________________________________
-- Author: AAVA
-- Created on:
-- Description: Silver pipeline (stored procedure) for workspace.silver.sl_shipment. Adds delivery_status and
--              carrier_code, and changes deduplication from "first record" to "latest record per shipment_id
--              by last_updated_ts". Existing table is altered in place (never dropped or recreated).
-- Version: 1 (KAN-6)
-- Updated on:
-- _____________________________________________
--
-- Target : workspace.silver.sl_shipment
-- Source : workspace.bronze.bz_shipment
-- Usage  : CALL workspace.silver.sp_load_sl_shipment();
--
-- Design notes
--  * Column-agnostic: only shipment_id, last_updated_ts, shipment_state and carrier_id are referenced by name.
--    All other existing columns flow through unchanged using MERGE "UPDATE SET * / INSERT *", so no existing
--    column is dropped, renamed or redefined.
--  * Idempotent: ADD COLUMNS is guarded by an information_schema check, MERGE is keyed on shipment_id and the
--    final dedupe step is a no-op when no duplicates exist. Safe to re-run.
--  * Step 3 removes duplicates already present from the old "keep first record" logic. It rewrites the data of the
--    existing Delta table with INSERT OVERWRITE (table, schema, history and grants are preserved).

CREATE OR REPLACE PROCEDURE workspace.silver.sp_load_sl_shipment()
LANGUAGE SQL
SQL SECURITY INVOKER
COMMENT 'KAN-6: Bronze to Silver load for sl_shipment with delivery_status, carrier_code and latest-record dedupe'
AS
BEGIN
  DECLARE v_missing_cols INT DEFAULT 0;

  -- ---------------------------------------------------------------------------
  -- Step 1: additive schema change (backward compatible, no drop / recreate)
  -- ---------------------------------------------------------------------------
  SET v_missing_cols = (
    SELECT 2 - COUNT(*)
    FROM workspace.information_schema.columns
    WHERE table_schema = 'silver'
      AND table_name = 'sl_shipment'
      AND column_name IN ('delivery_status', 'carrier_code')
  );

  IF v_missing_cols = 2 THEN
    ALTER TABLE workspace.silver.sl_shipment ADD COLUMNS (
      delivery_status STRING COMMENT 'KAN-6: D=DELIVERED, T=IN_TRANSIT, P=PENDING, X=CANCELLED, other=UNKNOWN (from bz_shipment.shipment_state)',
      carrier_code    STRING COMMENT 'KAN-6: UPPER(TRIM(bz_shipment.carrier_id))'
    );
  ELSEIF v_missing_cols = 1 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'sl_shipment has only one of delivery_status/carrier_code; manual review required';
  END IF;

  -- ---------------------------------------------------------------------------
  -- Step 2: upsert the latest Bronze record per shipment_id
  -- ---------------------------------------------------------------------------
  MERGE INTO workspace.silver.sl_shipment AS t
  USING (
    -- BEGIN_STAGING_QUERY
    SELECT
      r.rec.*,
      CASE r.rec.shipment_state
        WHEN 'D' THEN 'DELIVERED'
        WHEN 'T' THEN 'IN_TRANSIT'
        WHEN 'P' THEN 'PENDING'
        WHEN 'X' THEN 'CANCELLED'
        ELSE 'UNKNOWN'
      END AS delivery_status,
      UPPER(TRIM(r.rec.carrier_id)) AS carrier_code
    FROM (
      SELECT
        struct(s.*) AS rec,
        ROW_NUMBER() OVER (
          PARTITION BY s.shipment_id
          ORDER BY s.last_updated_ts DESC NULLS LAST, xxhash64(to_json(struct(s.*))) DESC
        ) AS rn
      FROM workspace.bronze.bz_shipment AS s
      WHERE s.shipment_id IS NOT NULL
    ) AS r
    WHERE r.rn = 1
    -- END_STAGING_QUERY
  ) AS src
  ON t.shipment_id = src.shipment_id
  -- Newer (or equal) Bronze record: refresh every column, including the new ones
  WHEN MATCHED AND (t.last_updated_ts IS NULL OR src.last_updated_ts >= t.last_updated_ts) THEN
    UPDATE SET *
  -- Silver already holds a newer record: keep it, only backfill the new derived columns
  WHEN MATCHED AND t.delivery_status IS NULL THEN
    UPDATE SET t.delivery_status = src.delivery_status, t.carrier_code = src.carrier_code
  WHEN NOT MATCHED THEN
    INSERT *;

  -- ---------------------------------------------------------------------------
  -- Step 3: remove duplicates created by the previous "keep first record" logic.
  -- Keeps the latest record per shipment_id by last_updated_ts; rows with a NULL
  -- shipment_id are left untouched.
  -- ---------------------------------------------------------------------------
  -- BEGIN_DEDUPE_QUERY
  INSERT OVERWRITE TABLE workspace.silver.sl_shipment
  SELECT r.rec.*
  FROM (
    SELECT
      struct(d.*) AS rec,
      ROW_NUMBER() OVER (
        PARTITION BY d.shipment_id
        ORDER BY d.last_updated_ts DESC NULLS LAST, xxhash64(to_json(struct(d.*))) DESC
      ) AS rn
    FROM workspace.silver.sl_shipment AS d
  ) AS r
  WHERE r.rn = 1 OR r.rec.shipment_id IS NULL;
  -- END_DEDUPE_QUERY
END;
