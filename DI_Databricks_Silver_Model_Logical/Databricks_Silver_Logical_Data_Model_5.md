_____________________________________________
## *Author*: AAVA
## *Created on*: 
## *Description*: Silver logical model update for the Sl_Shipment entity: adds Delivery Status and Carrier Code and records latest-record deduplication (KAN-4).
## *Version*: 5
## *Updated on*: 
_____________________________________________

## *Changes*:
1. Version 5 created from Jira ticket KAN-4.
2. Added attribute **Delivery Status** (string) to Sl_Shipment, derived from Bronze shipment state.
3. Added attribute **Carrier Code** (string) to Sl_Shipment, derived from Bronze carrier id.
4. Changed the deduplication rule of Sl_Shipment from "retain first record" to "retain latest record per shipment, ordered by last updated timestamp".
5. All existing Sl_Shipment attributes are unchanged (none dropped, renamed or retyped). Prior versions (1-4) are preserved.

## *Reason*:
1. Business requested delivery status and carrier information for reporting (KAN-4).

# 1. Silver Layer Logical Model - Sl_Shipment

## 1.1 Entity
**Sl_Shipment** - Conformed Silver shipment table (`workspace.silver.sl_shipment`) built from `workspace.bronze.bz_shipment`. Grain: one row per shipment_id.

## 1.2 Attributes
| Column Name | Description | Data Type | Status |
|---|---|---|---|
| shipment_id | Business identifier of the shipment (deduplication key). | string | Existing - unchanged |
| shipment_state | Raw shipment state code received from Bronze. | string | Existing - unchanged |
| carrier_id | Raw carrier identifier received from Bronze. | string | Existing - unchanged |
| last_updated_ts | Timestamp the shipment record was last updated in the source; drives deduplication. | timestamp | Existing - unchanged |
| delivery_status | Business-readable delivery status derived from shipment_state. | string | **New** |
| carrier_code | Standardised carrier code derived from carrier_id (trimmed, upper-case). | string | **New** |

> Only the attributes named in KAN-4 are listed; any other existing sl_shipment attributes are retained as-is and are out of scope for this change.

## 1.3 Business Rules
1. **delivery_status**: D = DELIVERED, T = IN_TRANSIT, P = PENDING, X = CANCELLED, any other value (including NULL) = UNKNOWN.
2. **carrier_code**: trim leading and trailing whitespace of carrier_id, then convert to upper case.
3. **Deduplication**: retain only the record with the latest last_updated_ts per shipment_id (NULL timestamps rank last).

## 1.4 Compatibility
1. Additive change only; downstream reports reading sl_shipment continue to work unchanged.
2. The table is altered in place and never dropped or recreated.
