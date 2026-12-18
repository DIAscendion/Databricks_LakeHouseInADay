_____________________________________________
## *Author*: AAVA
## *Created on*: 
## *Description*: Bronze-to-Silver data mapping for bz_shipment to sl_shipment: adds delivery_status and carrier_code and changes deduplication to retain the latest record per shipment_id.
## *Version*: 1
## *Updated on*: 
_____________________________________________

## *Changes*:
1. Version 1 of the Shipment Bronze-to-Silver data mapping, created from Jira KAN-5.
2. Added `delivery_status` (STRING) derived from `bz_shipment.shipment_state`.
3. Added `carrier_code` (STRING) derived from `bz_shipment.carrier_id`.
4. Deduplication changed from "keep first record" to "keep latest record by `last_updated_ts`".

## *Reason*:
Jira KAN-5 "Final Update Silver model": delivery status and carrier information are required for reporting.

# 1. Overview
| Item | Value |
|---|---|
| Source | `workspace.bronze.bz_shipment` |
| Target | `workspace.silver.sl_shipment` (existing Delta table; altered in place, never dropped or recreated) |
| Environment | Databricks, catalog `workspace`, schema `silver` |
| Grain | One row per `shipment_id` |
| Pipeline | `workspace.silver.sp_load_sl_shipment` (`DI_Databricks_Silver_DE_Pipeline/Databricks_Silver_Shipment_SP_1.sql`) |

# 2. Assumptions and Open Items
1. The repository contains no existing `bz_shipment` / `sl_shipment` definitions, mapping or pipeline. This document defines only the columns named in KAN-5: `shipment_id`, `shipment_state`, `carrier_id`, `last_updated_ts`, `delivery_status`, `carrier_code`.
2. **Before deployment, the full list of existing `sl_shipment` columns must be confirmed and added as pass-through mappings** (same name, same type, no transformation) in the pipeline and in section 3. They must remain unchanged.
3. `shipment_state` and `carrier_id` are assumed to be retained in `sl_shipment` unchanged; the new columns are additive.
4. `last_updated_ts` is assumed to exist in both `bz_shipment` and `sl_shipment`.
5. If two records for a `shipment_id` have an identical `last_updated_ts`, the winner is not deterministic. A tie-breaker (e.g. a Bronze load timestamp) should be agreed with the business.

# 3. Column Mapping
| Target Table | Target Column | Type | Source Table | Source Column | Change | Transformation Rule |
|---|---|---|---|---|---|---|
| sl_shipment | shipment_id | (existing) | bz_shipment | shipment_id | Unchanged | Pass-through; business key |
| sl_shipment | shipment_state | (existing) | bz_shipment | shipment_state | Unchanged | Pass-through |
| sl_shipment | carrier_id | (existing) | bz_shipment | carrier_id | Unchanged | Pass-through |
| sl_shipment | last_updated_ts | (existing) | bz_shipment | last_updated_ts | Unchanged | Pass-through; dedup ordering column |
| sl_shipment | *other existing columns* | (existing) | bz_shipment | *same* | Unchanged | Pass-through (to be confirmed, see 2.2) |
| sl_shipment | **delivery_status** | STRING | bz_shipment | shipment_state | **New** | See 3.1 |
| sl_shipment | **carrier_code** | STRING | bz_shipment | carrier_id | **New** | See 3.2 |

## 3.1 delivery_status
| bz_shipment.shipment_state | delivery_status |
|---|---|
| D | DELIVERED |
| T | IN_TRANSIT |
| P | PENDING |
| X | CANCELLED |
| any other value (including NULL) | UNKNOWN |

```sql
CASE shipment_state
  WHEN 'D' THEN 'DELIVERED'
  WHEN 'T' THEN 'IN_TRANSIT'
  WHEN 'P' THEN 'PENDING'
  WHEN 'X' THEN 'CANCELLED'
  ELSE 'UNKNOWN'
END
```
The mapping is applied to the raw `shipment_state` value, as specified in the ticket. It is case-sensitive and does not trim; lower-case or padded codes map to UNKNOWN. Confirm with the business whether that is intended.

## 3.2 carrier_code
```sql
UPPER(TRIM(carrier_id))
```
Leading and trailing whitespace is removed and the value is upper-cased. NULL stays NULL. The source `carrier_id` column is not altered.

# 4. Deduplication Logic
| | Previous | New |
|---|---|---|
| Rule | Keep first record per `shipment_id` | Keep latest record per `shipment_id` |
| Ordering | (first record) | `last_updated_ts DESC` |

```sql
ROW_NUMBER() OVER (PARTITION BY shipment_id ORDER BY last_updated_ts DESC NULLS LAST) = 1
```
Records with a NULL `last_updated_ts` rank last, so a dated record always wins.

# 5. Load Strategy and Backward Compatibility
1. `ALTER TABLE ... ADD COLUMNS` adds the two columns to the existing table (physical DDL script). The table is not dropped or recreated.
2. The pipeline reloads the table with `INSERT OVERWRITE` from the deduplicated Bronze set. This keeps the table, its schema and its grants, and is idempotent. It also removes duplicates left by the previous "first record" logic.
3. No existing column is dropped, renamed or retyped, so downstream reports that select existing columns keep working. Reports using `SELECT *` see two additional trailing columns.
4. Existing rows are backfilled by the first re-run of the pipeline.

# 6. Validation Queries
```sql
-- no duplicate shipment_id (expect 0 rows)
SELECT shipment_id, COUNT(*) FROM workspace.silver.sl_shipment GROUP BY shipment_id HAVING COUNT(*) > 1;

-- delivery_status only holds allowed values (expect 0 rows)
SELECT * FROM workspace.silver.sl_shipment
WHERE delivery_status NOT IN ('DELIVERED','IN_TRANSIT','PENDING','CANCELLED','UNKNOWN') OR delivery_status IS NULL;

-- status mapping agrees with source (expect 0 rows)
SELECT * FROM workspace.silver.sl_shipment
WHERE delivery_status <> CASE shipment_state WHEN 'D' THEN 'DELIVERED' WHEN 'T' THEN 'IN_TRANSIT'
  WHEN 'P' THEN 'PENDING' WHEN 'X' THEN 'CANCELLED' ELSE 'UNKNOWN' END;

-- carrier_code normalised (expect 0 rows)
SELECT * FROM workspace.silver.sl_shipment
WHERE carrier_code <=> UPPER(TRIM(carrier_id)) IS FALSE;

-- latest record retained (expect 0 rows)
SELECT s.shipment_id FROM workspace.silver.sl_shipment s
JOIN (SELECT shipment_id, MAX(last_updated_ts) m FROM workspace.bronze.bz_shipment GROUP BY shipment_id) b
  ON s.shipment_id = b.shipment_id
WHERE s.last_updated_ts <=> b.m IS FALSE;
```
