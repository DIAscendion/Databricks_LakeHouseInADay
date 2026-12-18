_____________________________________________
## *Author*: AAVA
## *Created on*:
## *Description*: Requirements extraction and task breakdown for Jira KAN-6 (CLONE - Update Silver model, sl_shipment)
## *Version*: 1
## *Updated on*:
_____________________________________________

# KAN-6 Requirements and Task Breakdown

## 1. Key Requirements
| # | Requirement | Detail |
|---|---|---|
| R1 | Add `delivery_status` (STRING) | Source `bz_shipment.shipment_state`: D=DELIVERED, T=IN_TRANSIT, P=PENDING, X=CANCELLED, any other value=UNKNOWN |
| R2 | Add `carrier_code` (STRING) | Source `bz_shipment.carrier_id`, trimmed and upper-cased |
| R3 | Change deduplication | Keep the latest record per `shipment_id` by `last_updated_ts`; replaces "keep first record" |
| R4 | Constraints | Do not drop or recreate the table; backward compatible; all existing columns and definitions unchanged |
| R5 | Impact | Update logical and physical Silver models, the Bronze-to-Silver mapping document (versioned) and the Silver pipeline (update and re-run); downstream reports must not break |

## 2. Acceptance Criteria
1. `sl_shipment` contains `delivery_status` and `carrier_code`, populated correctly.
2. No duplicate `shipment_id` values.
3. The latest record per `shipment_id` is retained based on `last_updated_ts`.
4. The data mapping document is updated and versioned.
5. The Silver pipeline executes successfully with the updated logic.
6. No existing columns are dropped or renamed.
7. Existing downstream reports continue to work.

## 3. Task Breakdown
| Part | Task | Covers | Artifact | Status |
|---|---|---|---|---|
| 1 | Analyse the ticket and locate existing sl_shipment / bz_shipment artifacts (none in repo) | R5 | - | Done |
| 2 | Update the logical model | R1, R2, R3, R4 | `DI_Databricks_Silver_Model_Logical/Databricks_Silver_Logical_Data_Model_5.md` | Done |
| 3 | Update the physical model (additive ALTER only) | R1, R2, R4 | `DI_Databricks_Silver_Model_Physical/Databricks_Silver_Model_Physical_2.sql` | Done |
| 4 | Update and version the data mapping document | R1, R2, R3 | `DI_Databricks_Silver_DQ_Data_Mapping/Databricks_Silver_DQ_Data_Mapping_2.md` | Done |
| 5 | Update the Silver pipeline (stored procedure) | R1, R2, R3, R4 | `DI_Databricks_Silver_DE_Pipeline/Databricks_Silver_Shipment_Load_Procedure_1.sql` | Done (not yet run in Databricks) |
| 6 | Write validation queries for the acceptance criteria | AC1-AC7 | `DI_Databricks_Silver_DE_Pipeline/Databricks_Silver_Shipment_Validation_1.sql` | Done |
| 7 | Add unit tests | R1, R2, R3 | `DI_Databricks_Silver_Pyspark_Unit_Test_Case_DIAS/test_Databricks_Silver_Shipment_Load.py` | Done (13 passing) |
| 8 | Deploy the procedure, run it in Databricks, run the validation queries | AC5 | - | Open |
| 9 | Confirm downstream reports still run | AC7 | - | Open |

## 4. Open Items
1. Deploy and run `workspace.silver.sp_load_sl_shipment()` in Databricks, then run the validation queries.
2. Confirm Silver column names match Bronze names (required by the MERGE `UPDATE SET *` / `INSERT *` pass-through).
3. Confirm whether `shipment_state` should be trimmed and upper-cased before mapping (currently an exact match, per the ticket).
