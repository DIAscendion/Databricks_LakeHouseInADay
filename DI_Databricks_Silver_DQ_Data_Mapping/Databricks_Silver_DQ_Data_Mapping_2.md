_____________________________________________
## *Author*: AAVA
## *Created on*:
## *Description*: Bronze-to-Silver data mapping update for bz_shipment -> sl_shipment (Jira KAN-6): new delivery_status and carrier_code columns and latest-record deduplication.
## *Version*: 2
## *Updated on*:
_____________________________________________

# Databricks Silver Data Mapping - sl_shipment (KAN-6)

## 1. Change Log
| Version | Change |
|---|---|
| 1 | Initial Bronze-to-Silver mapping (`Databricks_Silver_DQ_Data_Mapping_1.md`, unchanged). |
| 2 | KAN-6: added `delivery_status` and `carrier_code` to `silver.sl_shipment`; deduplication changed from first record to latest record per `shipment_id` by `last_updated_ts`. |

## 2. Scope
| Item | Value |
|---|---|
| Source | `workspace.bronze.bz_shipment` |
| Target | `workspace.silver.sl_shipment` |
| Load pattern | Delta MERGE keyed on `shipment_id` followed by in-place duplicate cleanup (no drop / recreate) |
| Pipeline | `workspace.silver.sp_load_sl_shipment()` |

## 3. New Column Mappings
| Target Column | Target Type | Source Column | Transformation | Notes |
|---|---|---|---|---|
| delivery_status | STRING | bz_shipment.shipment_state | `CASE shipment_state WHEN 'D' THEN 'DELIVERED' WHEN 'T' THEN 'IN_TRANSIT' WHEN 'P' THEN 'PENDING' WHEN 'X' THEN 'CANCELLED' ELSE 'UNKNOWN' END` | Exact, case-sensitive match on the four codes; any other value, including NULL, becomes `UNKNOWN`. |
| carrier_code | STRING | bz_shipment.carrier_id | `UPPER(TRIM(carrier_id))` | NULL stays NULL. |

### 3.1 delivery_status value map
| shipment_state | delivery_status |
|---|---|
| D | DELIVERED |
| T | IN_TRANSIT |
| P | PENDING |
| X | CANCELLED |
| any other value / NULL | UNKNOWN |

## 4. Existing Column Mappings
All existing `sl_shipment` columns keep their current source mapping, name, data type and transformation. They are passed through unchanged by the pipeline (MERGE `UPDATE SET *` / `INSERT *`).

## 5. Deduplication Logic
| Aspect | Before | After (v2) |
|---|---|---|
| Key | shipment_id | shipment_id |
| Ordering | first record retained | `last_updated_ts DESC NULLS LAST` - latest record retained |
| Tie-break | none | deterministic hash of the full row, so re-runs are stable |
| Rows with NULL shipment_id | - | Excluded from the Bronze load; left untouched in Silver |

```sql
ROW_NUMBER() OVER (
  PARTITION BY shipment_id
  ORDER BY last_updated_ts DESC NULLS LAST, xxhash64(to_json(struct(*))) DESC
) = 1
```

Duplicates already present in `sl_shipment` from the previous logic are removed in place by the same rule (INSERT OVERWRITE on the existing table).

## 6. Backward Compatibility
1. The table is altered with ADD COLUMNS only; it is not dropped or recreated.
2. No existing column is dropped, renamed or retyped.
3. Downstream reports that select explicit columns from `sl_shipment` are unaffected.

## 7. Validation (acceptance criteria)
Queries in `DI_Databricks_Silver_DE_Pipeline/Databricks_Silver_Shipment_Validation_1.sql`:
1. No duplicate `shipment_id`.
2. Silver `last_updated_ts` equals the Bronze maximum per `shipment_id`.
3. `delivery_status` populated and within the allowed domain; consistent with the mapping above.
4. `carrier_code` trimmed and upper case.
5. Column list unchanged apart from the two additions.

## 8. Assumptions
1. `bz_shipment` and `sl_shipment` both contain `shipment_id`, `last_updated_ts`; `bz_shipment` contains `shipment_state` and `carrier_id`. Their other columns were not available in the repository and are carried through by name.
2. Silver column names for all other attributes match the Bronze column names (required by MERGE `UPDATE SET *` / `INSERT *`).
3. `shipment_state` is not trimmed or case-normalised before mapping, per the requirement; values such as `d` or `' D'` map to `UNKNOWN`. Confirm with the business if normalisation is desired.
