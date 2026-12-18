_____________________________________________
## *Author*: AAVA
## *Created on*: 
## *Description*: Bronze-to-Silver data mapping for bz_shipment to sl_shipment including delivery_status, carrier_code and latest-record deduplication (KAN-4).
## *Version*: 1
## *Updated on*: 
_____________________________________________

## *Changes*:
1. Version 1 of the shipment Bronze-to-Silver mapping, created from Jira ticket KAN-4 (no earlier shipment mapping exists in the repository).
2. Added mappings for `delivery_status` and `carrier_code`.
3. Deduplication changed from first record to latest record per `shipment_id` by `last_updated_ts`.

# 1. Overview
| Item | Value |
|---|---|
| Source | `workspace.bronze.bz_shipment` |
| Target | `workspace.silver.sl_shipment` |
| Load procedure | `workspace.silver.sp_load_sl_shipment` (`DI_Databricks_Silver_DE_Pipeline/Databricks_Silver_Shipment_DE_Pipeline_1.sql`) |
| DDL | `DI_Databricks_Silver_Model_Physical/Databricks_Silver_Model_Physical_2.sql` |
| Load pattern | MERGE on `shipment_id` (table never dropped/recreated) |

# 2. Column Mapping
| Target Layer | Target Table | Target Field | Target Type | Source Layer | Source Table | Source Field | Transformation Rule | Change |
|---|---|---|---|---|---|---|---|---|
| Silver | sl_shipment | shipment_id | STRING | Bronze | bz_shipment | shipment_id | Direct; NULL ids excluded | Unchanged |
| Silver | sl_shipment | shipment_state | STRING | Bronze | bz_shipment | shipment_state | Direct | Unchanged |
| Silver | sl_shipment | carrier_id | STRING | Bronze | bz_shipment | carrier_id | Direct | Unchanged |
| Silver | sl_shipment | last_updated_ts | TIMESTAMP | Bronze | bz_shipment | last_updated_ts | Direct | Unchanged |
| Silver | sl_shipment | delivery_status | STRING | Bronze | bz_shipment | shipment_state | `CASE shipment_state WHEN 'D' THEN 'DELIVERED' WHEN 'T' THEN 'IN_TRANSIT' WHEN 'P' THEN 'PENDING' WHEN 'X' THEN 'CANCELLED' ELSE 'UNKNOWN' END` | **New** |
| Silver | sl_shipment | carrier_code | STRING | Bronze | bz_shipment | carrier_id | `UPPER(TRIM(carrier_id))` | **New** |

# 3. delivery_status Value Mapping
| shipment_state | delivery_status |
|---|---|
| D | DELIVERED |
| T | IN_TRANSIT |
| P | PENDING |
| X | CANCELLED |
| Any other value, including NULL | UNKNOWN |

The comparison is an exact match on the raw value (no trimming or case folding), as specified in KAN-4.

# 4. Deduplication Rule
| Aspect | Previous | New (v1 of this mapping) |
|---|---|---|
| Key | shipment_id | shipment_id |
| Record retained | First record | **Latest record** |
| Ordering | n/a | `last_updated_ts DESC NULLS LAST` |

```sql
ROW_NUMBER() OVER (PARTITION BY shipment_id ORDER BY last_updated_ts DESC NULLS LAST) = 1
```

1. Ties on last_updated_ts have no further tie-breaker in the current column set.
2. During MERGE, an existing Silver row is only overwritten when the incoming last_updated_ts is greater than or equal to the Silver value (or the Silver value is NULL), so an older Bronze row never replaces a newer Silver row.

# 5. Validation / Acceptance Checks
| Check | Expected |
|---|---|
| Duplicate shipment_id in sl_shipment | 0 (enforced by assert_true at the end of the procedure) |
| delivery_status domain | DELIVERED, IN_TRANSIT, PENDING, CANCELLED, UNKNOWN only |
| carrier_code = UPPER(TRIM(carrier_code)) | Always true |
| sl_shipment.last_updated_ts = MAX(bz_shipment.last_updated_ts) per shipment_id | Always true |
| Existing columns | None dropped, renamed or retyped |

# 6. Assumptions
1. `workspace.bronze.bz_shipment` and `workspace.silver.sl_shipment` exist with `shipment_id`, `shipment_state`, `carrier_id` and `last_updated_ts`; their definitions were not available in this repository.
2. Any other existing sl_shipment columns must be added to the procedure's column lists.
