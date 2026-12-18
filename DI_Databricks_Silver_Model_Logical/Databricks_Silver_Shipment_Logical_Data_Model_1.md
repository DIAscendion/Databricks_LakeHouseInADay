_____________________________________________
## *Author*: AAVA
## *Created on*: 
## *Description*: Silver logical data model update for sl_shipment adding delivery_status and carrier_code.
## *Version*: 1
## *Updated on*: 
_____________________________________________

## *Changes*:
1. Added attribute `delivery_status` (STRING) to `sl_shipment`.
2. Added attribute `carrier_code` (STRING) to `sl_shipment`.
3. Business rule change: one row per `shipment_id`, latest by `last_updated_ts`.
4. All existing attributes are unchanged.

## *Reason*: Jira KAN-5 "Final Update Silver model".

# 1. Entity: sl_shipment
| Attribute | Type | Status | Description |
|---|---|---|---|
| shipment_id | (existing) | Unchanged | Business key; unique in Silver |
| shipment_state | (existing) | Unchanged | Raw state code from Bronze (D, T, P, X, other) |
| carrier_id | (existing) | Unchanged | Raw carrier identifier from Bronze |
| last_updated_ts | (existing) | Unchanged | Last update timestamp; used to select the latest record |
| *other existing attributes* | (existing) | Unchanged | Not in the repository; to be confirmed before deployment |
| **delivery_status** | STRING | **New** | DELIVERED / IN_TRANSIT / PENDING / CANCELLED / UNKNOWN, derived from `shipment_state` |
| **carrier_code** | STRING | **New** | Trimmed, upper-cased `carrier_id` |

# 2. Business Rules
1. `shipment_id` is unique; the record with the latest `last_updated_ts` is kept.
2. `delivery_status`: D→DELIVERED, T→IN_TRANSIT, P→PENDING, X→CANCELLED, otherwise UNKNOWN.
3. `carrier_code` = UPPER(TRIM(`carrier_id`)).

# 3. Lineage
`bronze.bz_shipment` → `silver.sl_shipment` (see `DI_Databricks_Silver_Data_Mapping/Databricks_Silver_Shipment_Data_Mapping_1.md`).
