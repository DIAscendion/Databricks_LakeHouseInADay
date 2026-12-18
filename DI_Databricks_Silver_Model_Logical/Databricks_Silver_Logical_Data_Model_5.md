_____________________________________________
## *Author*: AAVA
## *Created on*:
## *Description*: Silver logical data model update for Sl_Shipment (delivery status, carrier code, latest-record deduplication) driven by Jira KAN-6
## *Version*: 5
## *Updated on*:
_____________________________________________

## *Changes*:
1. Version 5 created from Jira ticket KAN-6 ("CLONE - Update Silver model") as a new controlled version; versions 1-4 are not modified.
2. Added logical attribute `Delivery_Status` (string) to Silver entity `Sl_Shipment`.
3. Added logical attribute `Carrier_Code` (string) to Silver entity `Sl_Shipment`.
4. Changed the logical deduplication rule of `Sl_Shipment` from "retain first record per Shipment_Id" to "retain latest record per Shipment_Id based on Last_Updated_Ts".
5. All existing attributes of `Sl_Shipment` are preserved with unchanged names and definitions (no drops, renames or type changes).

## *Reason*:
1. The business requested delivery status and carrier information for reporting (KAN-6).
2. Downstream reports that read `sl_shipment` must keep working; the change is purely additive and backward compatible.

# 1. Entity: Sl_Shipment (Silver) - changes only

Source: `bz_shipment` (Bronze). Catalog `workspace`, schema `silver`.

## 1.1 New attributes
| Attribute | Logical Type | Nullable | Source (Bronze) | Derivation |
|---|---|---|---|---|
| Delivery_Status | string | Yes | `bz_shipment.shipment_state` | `D` -> `DELIVERED`, `T` -> `IN_TRANSIT`, `P` -> `PENDING`, `X` -> `CANCELLED`, any other value (including NULL) -> `UNKNOWN` |
| Carrier_Code | string | Yes | `bz_shipment.carrier_id` | Trim leading/trailing whitespace, convert to upper case |

## 1.2 Business rules
| Rule | Description |
|---|---|
| Uniqueness | Exactly one row per `Shipment_Id` in `Sl_Shipment`. |
| Survivorship | The record with the greatest `Last_Updated_Ts` wins (NULL timestamps rank last). Replaces the previous "first record wins" rule. |
| Backward compatibility | Existing attributes, data types and the table itself are unchanged; new attributes are appended. |

## 1.3 Impact
| Area | Impact |
|---|---|
| Physical model | `DI_Databricks_Silver_Model_Physical/Databricks_Silver_Model_Physical_2.sql` adds the two columns via ALTER TABLE ADD COLUMNS. |
| Data mapping | `DI_Databricks_Silver_DQ_Data_Mapping/Databricks_Silver_DQ_Data_Mapping_2.md` (version 2). |
| Pipeline | `DI_Databricks_Silver_DE_Pipeline/Databricks_Silver_Shipment_Load_Procedure_1.sql` must be deployed and re-run. |
| Downstream reports | No breaking change: no column removed or renamed; additional columns are ignored by existing queries that select explicit columns. |
