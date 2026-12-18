_____________________________________________
## *Author*: AAVA
## *Created on*: 
## *Description*: Silver logical data model update for Sl_Shipment (Bronze source: Bz_Shipment) adding Delivery Status and Carrier Code and changing the deduplication rule to latest-record-wins, per Jira KAN-4
## *Version*: 5
## *Updated on*: 
_____________________________________________

## *Changes*:
1. Version 5 created from Jira ticket KAN-4 (Update Silver model).
2. Added logical column **Delivery Status** (string) to Sl_Shipment, derived from Bz_Shipment `shipment_state`.
3. Added logical column **Carrier Code** (string) to Sl_Shipment, derived from Bz_Shipment `carrier_id`.
4. Changed the Sl_Shipment deduplication rule from "retain first record" to "retain latest record per `shipment_id`, determined by `last_updated_ts`".
5. All existing Sl_Shipment columns are unchanged (no drop, rename or retype). Versions 1-4 of this model are retained unmodified.

## *Reason*:
1. Change requested from Jira ticket KAN-4: delivery status and carrier information are required for reporting.
2. Downstream reports on `sl_shipment` must not break, so the change is additive and backward compatible.

# 1. Sl_Shipment - Delta of Changes

## 1.1 Added Columns
| Column Name | Description | Data Type | Source | Rule |
|---|---|---|---|---|
| Delivery Status | Business-readable delivery status of the shipment. | string | `bz_shipment.shipment_state` | `D` -> DELIVERED; `T` -> IN_TRANSIT; `P` -> PENDING; `X` -> CANCELLED; any other value (including NULL) -> UNKNOWN |
| Carrier Code | Standardized carrier code of the shipment. | string | `bz_shipment.carrier_id` | Trim leading and trailing whitespace, then convert to uppercase |

## 1.2 Deduplication Rule
| Item | Previous | New |
|---|---|---|
| Grain | One record per `shipment_id` | One record per `shipment_id` (unchanged) |
| Record retained | First record | Latest record, i.e. greatest `last_updated_ts` |
| Ordering column | n/a | `last_updated_ts` (descending; NULL values rank last) |

## 1.3 Unchanged Columns
All pre-existing Sl_Shipment columns (including `shipment_id`, `shipment_state`, `carrier_id` and `last_updated_ts`) are retained exactly as defined. `shipment_state` and `carrier_id` keep their current values; the new columns are derived additions.

## 1.4 Assumptions and Open Points
1. The existing Sl_Shipment / Bz_Shipment column definitions are not present in this repository; the full Sl_Shipment column listing is therefore not repeated here and should be taken from the deployed table.
2. `bz_shipment` and `sl_shipment` are assumed to contain `shipment_id`, `shipment_state`, `carrier_id` and `last_updated_ts`, as named in KAN-4.
3. The `shipment_state` mapping is an exact match as specified (case-sensitive, no trimming); `d`, ` D` or NULL therefore map to UNKNOWN. Confirm with the business if case/whitespace-insensitive matching is wanted.
4. Records with a NULL `shipment_id` cannot be keyed and are not loaded to Silver.
5. Rows with identical `last_updated_ts` for the same `shipment_id` have no further tie-breaker in the requirement; one of them is retained.
