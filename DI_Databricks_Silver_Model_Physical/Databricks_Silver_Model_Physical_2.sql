/*
_____________________________________________
## *Author*: AAVA
## *Created on*:
## *Description*: Physical Silver model change for workspace.silver.sl_shipment - additive columns delivery_status and carrier_code (ALTER only; table is not dropped or recreated).
## *Version*: 2
## *Updated on*:
_____________________________________________

## *Changes*:
1. Version 2 created from Jira KAN-6 (CLONE - Update Silver model).
2. Added delivery_status STRING (source: bz_shipment.shipment_state, mapped).
3. Added carrier_code STRING (source: bz_shipment.carrier_id, trimmed and upper-cased).
4. No existing column is dropped, renamed or retyped. Existing rows get NULL until the Silver pipeline
   (workspace.silver.sp_load_sl_shipment, Databricks_Silver_DE_Pipeline_4.sql) is re-run and backfills them.
5. Deduplication is a pipeline concern (latest row per shipment_id by last_updated_ts); no physical constraint is added.

Environment: Databricks, Catalog: workspace, Schema: silver
*/

ALTER TABLE workspace.silver.sl_shipment ADD COLUMNS (
  delivery_status STRING COMMENT 'Mapped from bz_shipment.shipment_state: D=DELIVERED, T=IN_TRANSIT, P=PENDING, X=CANCELLED, other=UNKNOWN',
  carrier_code STRING COMMENT 'bz_shipment.carrier_id trimmed and upper-cased'
);
