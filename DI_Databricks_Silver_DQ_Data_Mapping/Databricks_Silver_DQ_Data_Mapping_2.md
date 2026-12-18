_____________________________________________
## *Author*: AAVA
## *Created on*:   
## *Description*: Bronze-to-Silver data mapping update for shipment (bz_shipment -> sl_shipment) adding delivery_status and carrier_code and changing deduplication to latest record per shipment_id, per Jira KAN-4.
## *Version*: 2
## *Updated on*: 
_____________________________________________

# Databricks Silver DQ Data Mapping - Shipment Update (KAN-4)

## 1. Overview
Version 2 of the Bronze-to-Silver mapping documents the KAN-4 change to `workspace.silver.sl_shipment`. Version 1 (`Databricks_Silver_DQ_Data_Mapping_1.md`) is retained unchanged. The change is additive: two columns are added, the deduplication rule changes, and every existing column keeps its current mapping.

## 2. Changes vs Version 1
| # | Change | Detail |
|---|---|---|
| 1 | New column `delivery_status` | Derived from `bz_shipment.shipment_state` |
| 2 | New column `carrier_code` | Derived from `bz_shipment.carrier_id` |
| 3 | Deduplication | First record retained -> latest record per `shipment_id` by `last_updated_ts` |
| 4 | Existing columns | Unchanged (no drop, rename or retype) |

## 3. Data Mapping - Shipment

| Target Layer | Target Table | Target Field | Source Layer | Source Table | Source Field | Validation Rule | Transformation Rule |
|---|---|---|---|---|---|---|---|
| Silver | `workspace.silver.sl_shipment` | `delivery_status` (STRING, new) | Bronze | `workspace.bronze.bz_shipment` | `shipment_state` | Result must be one of `DELIVERED`, `IN_TRANSIT`, `PENDING`, `CANCELLED`, `UNKNOWN`; never NULL | `CASE WHEN shipment_state = 'D' THEN 'DELIVERED' WHEN shipment_state = 'T' THEN 'IN_TRANSIT' WHEN shipment_state = 'P' THEN 'PENDING' WHEN shipment_state = 'X' THEN 'CANCELLED' ELSE 'UNKNOWN' END` |
| Silver | `workspace.silver.sl_shipment` | `carrier_code` (STRING, new) | Bronze | `workspace.bronze.bz_shipment` | `carrier_id` | Nullable; if present must equal `upper(trim(carrier_code))` | `upper(trim(carrier_id))` |
| Silver | `workspace.silver.sl_shipment` | All existing columns | Bronze | `workspace.bronze.bz_shipment` | Same-named existing columns | Unchanged | Unchanged (pass-through of the existing mapping from version 1 / current pipeline) |

### 3.1 delivery_status Value Map
| shipment_state (Bronze) | delivery_status (Silver) |
|---|---|
| D | DELIVERED |
| T | IN_TRANSIT |
| P | PENDING |
| X | CANCELLED |
| Any other value, including NULL | UNKNOWN |

## 4. Deduplication Logic

| Item | Previous | New |
|---|---|---|
| Business key | `shipment_id` | `shipment_id` |
| Rule | Retain first record | Retain latest record |
| Ordering | n/a | `last_updated_ts` DESC, NULLs last |
| Expression | n/a | `row_number() OVER (PARTITION BY shipment_id ORDER BY last_updated_ts DESC NULLS LAST) = 1` |
| Null key | n/a | Records with NULL `shipment_id` are excluded |

## 5. Load Strategy (Silver Pipeline)
Pipeline: `DI_Databricks_Silver_DE_Pipeline/Databricks_Silver_Shipment_DE_Pipeline_1.py`
1. Add `delivery_status` and `carrier_code` to `sl_shipment` with `ALTER TABLE ... ADD COLUMNS` if missing (table is not dropped or recreated).
2. Read `workspace.bronze.bz_shipment`, keep the latest record per `shipment_id`, derive the two new columns.
3. `MERGE` into `workspace.silver.sl_shipment` on `shipment_id`: update matched rows when `last_updated_ts` is NULL in the target or the source `last_updated_ts` is >= the target's (so a re-run back-fills the new columns and the latest record wins); insert unmatched rows. Only columns present in both Bronze and Silver (plus the two new columns) are written; Silver-only columns are untouched on update.
4. Validate that no `shipment_id` is duplicated in `sl_shipment`; fail the run otherwise.
The merge on a unique key makes the pipeline idempotent.

## 6. Validation Queries
See `DI_Databricks_Silver_Model_Physical/Databricks_Silver_Model_Physical_2.sql` section 3 (duplicate check, domain check, carrier normalization check, latest-record check).

## 7. Backward Compatibility
- No column is dropped, renamed or retyped; the table is not recreated.
- New columns are appended and are NULL for existing rows only until the pipeline is re-run.
- Downstream reports selecting existing columns are unaffected.

## 8. Assumptions
1. Existing Bronze/Silver shipment column definitions are not in this repository; existing columns are mapped by name (pass-through).
2. `last_updated_ts` exists in both `bz_shipment` and `sl_shipment`.
3. `shipment_state` matching is exact (case-sensitive, untrimmed) as specified in KAN-4.
4. Bronze schema is `workspace.bronze`.
