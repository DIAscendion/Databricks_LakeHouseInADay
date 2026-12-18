-- _____________________________________________
-- ## *Author*: AAVA
-- ## *Description*: Physical DDL change for workspace.silver.sl_shipment (Jira KAN-5): add delivery_status and carrier_code.
-- ## *Version*: 1
-- _____________________________________________
-- The existing table is altered in place. It is NOT dropped or recreated, and no existing column is changed.
-- Run once. ADD COLUMNS fails if a column already exists, which makes accidental re-runs visible.

ALTER TABLE workspace.silver.sl_shipment ADD COLUMNS (
  delivery_status STRING COMMENT 'DELIVERED/IN_TRANSIT/PENDING/CANCELLED/UNKNOWN derived from bz_shipment.shipment_state',
  carrier_code    STRING COMMENT 'UPPER(TRIM(bz_shipment.carrier_id))'
);
