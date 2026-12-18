_____________________________________________
## *Author*: AAVA
## *Created on*: 
## *Description*: Silver logical data model update for Sl_Shipment adding delivery status and carrier code and changing deduplication to keep the latest record
## *Version*: 5
## *Updated on*: 
_____________________________________________

## *Changes*:
1. Version 5 created from Jira KAN-6 (CLONE - Update Silver model).
2. Added attribute `delivery_status` (string) to Sl_Shipment.
3. Added attribute `carrier_code` (string) to Sl_Shipment.
4. Changed the Sl_Shipment deduplication rule from keep-first to keep-latest per `shipment_id` using `last_updated_ts`.
5. All existing Sl_Shipment attributes are unchanged (none dropped, renamed or retyped). Version 4 content for all other Silver entities is unchanged.

## *Reason*:
1. The business requires delivery status and carrier information for reporting.
2. Retaining the latest shipment record guarantees reports see the current state of each shipment.

# 1. Sl_Shipment - Added Attributes
| Attribute | Type | Source (Bronze `bz_shipment`) | Description |
|---|---|---|---|
| `delivery_status` | string | `shipment_state` | Business delivery status: D = DELIVERED, T = IN_TRANSIT, P = PENDING, X = CANCELLED, any other value = UNKNOWN |
| `carrier_code` | string | `carrier_id` | Carrier identifier with leading and trailing whitespace removed, upper-cased |

# 2. Sl_Shipment - Business Rules
| Rule | Definition |
|---|---|
| Uniqueness | One row per `shipment_id` |
| Deduplication | Retain the record with the latest `last_updated_ts` per `shipment_id` (previously: first record) |
| Backward compatibility | Existing columns and their definitions are preserved; changes are additive only; downstream reports on `sl_shipment` are unaffected |

# 3. Assumptions Made
1. The full list of existing Sl_Shipment attributes was not available in the repository; they are carried forward unchanged and not repeated here.
2. `shipment_state` values are matched exactly (no trimming or case folding), as specified in KAN-6.
3. Rows with a NULL `shipment_id` are not loaded because they cannot be deduplicated.
