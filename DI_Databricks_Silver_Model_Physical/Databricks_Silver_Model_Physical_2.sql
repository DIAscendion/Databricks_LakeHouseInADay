-- _____________________________________________
-- Author: AAVA
-- Created on:
-- Description: Physical Silver model change for workspace.silver.sl_shipment (Jira KAN-6).
--              Additive, backward-compatible ALTER only: the table is NOT dropped or recreated and all
--              existing columns, data types and partitioning remain unchanged.
-- Version: 2
-- Updated on:
-- _____________________________________________

-- Catalog: workspace | Schema: silver

-- Change summary
--   + delivery_status STRING  <- bz_shipment.shipment_state (D/T/P/X mapped, otherwise UNKNOWN)
--   + carrier_code    STRING  <- UPPER(TRIM(bz_shipment.carrier_id))
--   Deduplication: latest record per shipment_id by last_updated_ts (previously first record).

-- Run once. workspace.silver.sp_load_sl_shipment() performs the same guarded change automatically,
-- so this script is only needed when deploying the DDL separately from the pipeline.
ALTER TABLE workspace.silver.sl_shipment ADD COLUMNS (
  delivery_status STRING COMMENT 'KAN-6: D=DELIVERED, T=IN_TRANSIT, P=PENDING, X=CANCELLED, other=UNKNOWN (from bz_shipment.shipment_state)',
  carrier_code    STRING COMMENT 'KAN-6: UPPER(TRIM(bz_shipment.carrier_id))'
);

-- Rollback (metadata only; existing columns are unaffected). Requires column mapping mode 'name':
--   ALTER TABLE workspace.silver.sl_shipment SET TBLPROPERTIES ('delta.columnMapping.mode' = 'name');
--   ALTER TABLE workspace.silver.sl_shipment DROP COLUMNS (delivery_status, carrier_code);
