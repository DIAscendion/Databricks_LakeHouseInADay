/*
_____________________________________________
## *Author*: AAVA
## *Created on*:
## *Description*: Silver pipeline (stored procedure) for workspace.silver.sl_shipment. Adds delivery_status and carrier_code, and keeps the latest record per shipment_id (by last_updated_ts) instead of the first.
## *Version*: 4
## *Updated on*:
_____________________________________________

Jira: KAN-6 (CLONE - Update Silver model)

Behaviour
  1. Adds delivery_status / carrier_code to the existing table with ALTER TABLE ADD COLUMNS (no drop / recreate).
  2. Builds the source set from workspace.bronze.bz_shipment:
       - delivery_status : D->DELIVERED, T->IN_TRANSIT, P->PENDING, X->CANCELLED, anything else->UNKNOWN
       - carrier_code    : UPPER(TRIM(carrier_id))
       - dedup           : latest row per shipment_id by last_updated_ts (replaces keep-first)
  3. Removes rows of any shipment_id that is duplicated in the current Silver table (left over from the old
     keep-first logic); the MERGE below re-inserts the latest Bronze record for those ids.
  4. MERGEs the deduplicated set into Silver. UPDATE SET * / INSERT * only touch columns that exist in
     both source and target, so all existing Silver columns and their definitions are preserved.
  5. Fails the run if duplicates remain or delivery_status is NULL.

Re-runnable: the load is idempotent (MERGE on shipment_id).
*/

CREATE OR REPLACE PROCEDURE workspace.silver.sp_load_sl_shipment()
LANGUAGE SQL
SQL SECURITY INVOKER
COMMENT 'KAN-6: Bronze bz_shipment -> Silver sl_shipment (delivery_status, carrier_code, latest-record dedup)'
AS
BEGIN
  DECLARE missing_cols INT;
  DECLARE dup_count BIGINT;
  DECLARE null_status_count BIGINT;

  -- 1. Schema evolution (additive only, idempotent)
  SET missing_cols = (
    SELECT COUNT(*) FROM (VALUES ('delivery_status'), ('carrier_code')) AS req(column_name)
    WHERE NOT EXISTS (
      SELECT 1 FROM workspace.information_schema.columns c
      WHERE c.table_schema = 'silver' AND c.table_name = 'sl_shipment' AND c.column_name = req.column_name
    )
  );
  IF missing_cols = 2 THEN
    ALTER TABLE workspace.silver.sl_shipment ADD COLUMNS (delivery_status STRING, carrier_code STRING);
  ELSEIF missing_cols = 1 THEN
    IF NOT EXISTS (SELECT 1 FROM workspace.information_schema.columns
                   WHERE table_schema = 'silver' AND table_name = 'sl_shipment' AND column_name = 'delivery_status') THEN
      ALTER TABLE workspace.silver.sl_shipment ADD COLUMNS (delivery_status STRING);
    ELSE
      ALTER TABLE workspace.silver.sl_shipment ADD COLUMNS (carrier_code STRING);
    END IF;
  END IF;

  -- 2. Remove legacy duplicates (re-inserted from Bronze by the MERGE below)
  DELETE FROM workspace.silver.sl_shipment
  WHERE shipment_id IN (
    SELECT shipment_id FROM workspace.silver.sl_shipment
    GROUP BY shipment_id HAVING COUNT(*) > 1
  );

  -- 3. Upsert latest record per shipment_id
  MERGE INTO workspace.silver.sl_shipment AS tgt
  USING (
    -- BEGIN_SOURCE_QUERY
    SELECT
      b.*,
      CASE b.shipment_state
        WHEN 'D' THEN 'DELIVERED'
        WHEN 'T' THEN 'IN_TRANSIT'
        WHEN 'P' THEN 'PENDING'
        WHEN 'X' THEN 'CANCELLED'
        ELSE 'UNKNOWN'
      END AS delivery_status,
      UPPER(TRIM(b.carrier_id)) AS carrier_code
    FROM workspace.bronze.bz_shipment AS b
    WHERE b.shipment_id IS NOT NULL
    QUALIFY ROW_NUMBER() OVER (
      PARTITION BY b.shipment_id
      ORDER BY b.last_updated_ts DESC NULLS LAST
    ) = 1
    -- END_SOURCE_QUERY
  ) AS src
  ON tgt.shipment_id = src.shipment_id
  WHEN MATCHED THEN UPDATE SET *
  WHEN NOT MATCHED THEN INSERT *;

  -- 4. Post-load validation
  SET dup_count = (
    SELECT COUNT(*) FROM (
      SELECT shipment_id FROM workspace.silver.sl_shipment GROUP BY shipment_id HAVING COUNT(*) > 1
    )
  );
  SET null_status_count = (
    SELECT COUNT(*) FROM workspace.silver.sl_shipment WHERE delivery_status IS NULL
  );
  IF dup_count > 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'sl_shipment validation failed: duplicate shipment_id values found';
  END IF;
  IF null_status_count > 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'sl_shipment validation failed: delivery_status is NULL for some rows';
  END IF;
END;

-- Execute / re-run
-- CALL workspace.silver.sp_load_sl_shipment();
