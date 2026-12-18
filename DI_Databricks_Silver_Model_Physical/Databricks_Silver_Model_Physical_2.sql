/*
_____________________________________________
## *Author*: AAVA
## *Created on*: 
## *Description*: Physical Silver model change for workspace.silver.sl_shipment: additive columns delivery_status and carrier_code (KAN-4). No drop/recreate of the table.
## *Version*: 2
## *Updated on*: 
_____________________________________________
*/

-- Jira: KAN-4 (Update Silver model)
-- Environment: Databricks, catalog workspace, schema silver
--
-- Constraints honoured:
--   * The existing table is NOT dropped or recreated (ALTER TABLE ... ADD COLUMNS only).
--   * Existing columns are not dropped, renamed or retyped (backward compatible for downstream reports).
--   * New columns are appended and nullable, so existing SELECT / INSERT consumers keep working.
--   * The statement is re-runnable (IF NOT EXISTS).

ALTER TABLE workspace.silver.sl_shipment ADD COLUMNS (
  IF NOT EXISTS delivery_status STRING COMMENT 'Delivery status derived from bz_shipment.shipment_state: D=DELIVERED, T=IN_TRANSIT, P=PENDING, X=CANCELLED, other/NULL=UNKNOWN',
  IF NOT EXISTS carrier_code    STRING COMMENT 'Carrier code from bz_shipment.carrier_id, trimmed and upper-cased'
);

-- Post-change verification (read-only)
DESCRIBE TABLE workspace.silver.sl_shipment;
