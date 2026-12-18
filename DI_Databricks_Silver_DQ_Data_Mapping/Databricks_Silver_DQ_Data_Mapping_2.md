_____________________________________________
## *Author*: AAVA
## *Created on*:   
## *Description*: Bronze-to-Silver data mapping update for bz_shipment -> sl_shipment (delivery_status, carrier_code, latest-record deduplication).
## *Version*: 2
## *Updated on*: 
_____________________________________________

## *Changes*:
1. Version 2 created from Jira KAN-6 (CLONE - Update Silver model).
2. Added mapping for `delivery_status` and `carrier_code`.
3. Replaced the keep-first deduplication of `sl_shipment` with keep-latest by `last_updated_ts`.
4. Version 1 (Databricks_Silver_DQ_Data_Mapping_1.md) is retained unchanged.

# Databricks Silver Data Mapping - sl_shipment

## 1. Overview
| Item | Value |
|---|---|
| Source | `workspace.bronze.bz_shipment` |
| Target | `workspace.silver.sl_shipment` |
| Pipeline | `workspace.silver.sp_load_sl_shipment` (Databricks_Silver_DE_Pipeline_4.sql) |
| Load pattern | Idempotent MERGE on `shipment_id` |

## 2. New Column Mappings
| Target Column | Type | Source Column | Transformation Rule |
|---|---|---|---|
| `delivery_status` | STRING | `bz_shipment.shipment_state` | `CASE shipment_state WHEN 'D' THEN 'DELIVERED' WHEN 'T' THEN 'IN_TRANSIT' WHEN 'P' THEN 'PENDING' WHEN 'X' THEN 'CANCELLED' ELSE 'UNKNOWN' END` |
| `carrier_code` | STRING | `bz_shipment.carrier_id` | `UPPER(TRIM(carrier_id))` |

### 2.1 delivery_status value map
| shipment_state | delivery_status |
|---|---|
| D | DELIVERED |
| T | IN_TRANSIT |
| P | PENDING |
| X | CANCELLED |
| Any other value (including NULL) | UNKNOWN |

## 3. Deduplication Rule (changed)
| Aspect | Previous | New |
|---|---|---|
| Key | `shipment_id` | `shipment_id` |
| Record retained | First record | Latest record |
| Ordering | n/a | `last_updated_ts` DESC (NULLs last) |
| Expression | n/a | `ROW_NUMBER() OVER (PARTITION BY shipment_id ORDER BY last_updated_ts DESC NULLS LAST) = 1` |

Rows with NULL `shipment_id` are excluded. Legacy duplicates already in `sl_shipment` are removed and replaced by the latest Bronze record on the next run.

## 4. Existing Columns
All other `sl_shipment` columns keep their existing Bronze-to-Silver mappings, names and data types (no drops or renames).

## 5. Validation (executed by the pipeline)
| Check | Expectation |
|---|---|
| Duplicate `shipment_id` in `sl_shipment` | 0 |
| `delivery_status` NULL | 0 |
| `delivery_status` domain | DELIVERED, IN_TRANSIT, PENDING, CANCELLED, UNKNOWN |
| `carrier_code` | Trimmed and upper-case |

## 6. Compatibility
Changes are additive (`ALTER TABLE ... ADD COLUMNS`); the table is not dropped or recreated, so downstream reports on `sl_shipment` continue to work.
