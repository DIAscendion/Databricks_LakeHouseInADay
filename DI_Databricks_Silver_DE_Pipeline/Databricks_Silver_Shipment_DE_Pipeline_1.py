"""
_____________________________________________
## *Author*: AAVA
## *Created on*:
## *Description*: Databricks Silver DE Pipeline for workspace.silver.sl_shipment (Bronze source: bz_shipment). Adds delivery_status and carrier_code and replaces first-record deduplication with latest-record-per-shipment_id (ordered by last_updated_ts). Jira KAN-4.
## *Version*: 1
## *Updated on*:
_____________________________________________
"""

from pyspark.sql import SparkSession, DataFrame, Window
from pyspark.sql import functions as F
from delta.tables import DeltaTable
import logging
import sys
from typing import List


class ShipmentPipelineConfig:
    BRONZE_TABLE = "workspace.bronze.bz_shipment"
    SILVER_TABLE = "workspace.silver.sl_shipment"
    PIPELINE_NAME = "databricks_silver_shipment_de_pipeline_v1"

    BUSINESS_KEY = "shipment_id"
    ORDER_COLUMN = "last_updated_ts"

    # New Silver columns added by KAN-4 (name -> Spark SQL type); existing columns are never touched.
    NEW_COLUMNS = {"delivery_status": "STRING", "carrier_code": "STRING"}

    DELIVERY_STATUS_MAP = {
        "D": "DELIVERED",
        "T": "IN_TRANSIT",
        "P": "PENDING",
        "X": "CANCELLED",
    }
    DELIVERY_STATUS_DEFAULT = "UNKNOWN"


class LogFactory:
    @staticmethod
    def get_logger() -> logging.Logger:
        logger = logging.getLogger("DatabricksSilverShipmentDEPipelineV1")
        logger.setLevel(logging.INFO)
        if not logger.handlers:
            handler = logging.StreamHandler(sys.stdout)
            handler.setFormatter(logging.Formatter("%(asctime)s - %(levelname)s - %(message)s"))
            logger.addHandler(handler)
        return logger


class ShipmentTransformations:
    @staticmethod
    def delivery_status(state_col: str = "shipment_state"):
        """Map shipment_state codes to delivery_status; any other value (including NULL) -> UNKNOWN."""
        expr = None
        for code, status in ShipmentPipelineConfig.DELIVERY_STATUS_MAP.items():
            condition = F.col(state_col) == F.lit(code)
            expr = F.when(condition, F.lit(status)) if expr is None else expr.when(condition, F.lit(status))
        return expr.otherwise(F.lit(ShipmentPipelineConfig.DELIVERY_STATUS_DEFAULT))

    @staticmethod
    def carrier_code(carrier_col: str = "carrier_id"):
        """Trim leading/trailing whitespace and convert to uppercase."""
        return F.upper(F.trim(F.col(carrier_col)))

    @staticmethod
    def keep_latest_per_shipment(df: DataFrame) -> DataFrame:
        """Retain only the record with the greatest last_updated_ts per shipment_id (NULL timestamps rank last)."""
        window = Window.partitionBy(ShipmentPipelineConfig.BUSINESS_KEY).orderBy(
            F.col(ShipmentPipelineConfig.ORDER_COLUMN).desc_nulls_last()
        )
        return (
            df.filter(F.col(ShipmentPipelineConfig.BUSINESS_KEY).isNotNull())
            .withColumn("_rn", F.row_number().over(window))
            .filter(F.col("_rn") == 1)
            .drop("_rn")
        )

    @staticmethod
    def build_silver(bronze_df: DataFrame, target_columns: List[str]) -> DataFrame:
        """
        Deduplicate Bronze to the latest record per shipment_id, derive the new columns and project onto the
        columns that exist in the Silver table. Existing Silver columns are passed through from the Bronze
        column of the same name; Silver-only columns are left to the merge (untouched on update).
        """
        deduped = ShipmentTransformations.keep_latest_per_shipment(bronze_df)
        derived = (
            deduped.withColumn("delivery_status", ShipmentTransformations.delivery_status())
            .withColumn("carrier_code", ShipmentTransformations.carrier_code())
        )
        projected = [c for c in target_columns if c in derived.columns]
        return derived.select(*projected)


class ShipmentSilverLoader:
    def __init__(self, spark: SparkSession, logger: logging.Logger):
        self.spark = spark
        self.logger = logger

    def ensure_new_columns(self, table: str = ShipmentPipelineConfig.SILVER_TABLE) -> None:
        """Additive schema change only: ALTER TABLE ADD COLUMNS for missing columns (no drop / recreate)."""
        existing = {c.lower() for c in self.spark.table(table).columns}
        missing = [(n, t) for n, t in ShipmentPipelineConfig.NEW_COLUMNS.items() if n.lower() not in existing]
        if missing:
            ddl = ", ".join(f"{n} {t}" for n, t in missing)
            self.spark.sql(f"ALTER TABLE {table} ADD COLUMNS ({ddl})")
            self.logger.info(f"Added columns to {table}: {[n for n, _ in missing]}")

    def merge(self, source_df: DataFrame, table: str = ShipmentPipelineConfig.SILVER_TABLE) -> None:
        key = ShipmentPipelineConfig.BUSINESS_KEY
        order_col = ShipmentPipelineConfig.ORDER_COLUMN
        update_cols = [c for c in source_df.columns if c != key]
        set_map = {c: f"s.{c}" for c in update_cols}
        insert_map = {c: f"s.{c}" for c in source_df.columns}

        # Latest wins: a replay (>=) also back-fills the new columns on rows already in Silver.
        update_condition = f"t.{order_col} IS NULL OR s.{order_col} >= t.{order_col}"

        (
            DeltaTable.forName(self.spark, table)
            .alias("t")
            .merge(source_df.alias("s"), f"t.{key} <=> s.{key}")
            .whenMatchedUpdate(condition=update_condition, set=set_map)
            .whenNotMatchedInsert(values=insert_map)
            .execute()
        )
        self.logger.info(f"Merged records into {table} on key [{key}].")

    def validate_no_duplicates(self, table: str = ShipmentPipelineConfig.SILVER_TABLE) -> None:
        key = ShipmentPipelineConfig.BUSINESS_KEY
        dupes = self.spark.table(table).groupBy(key).count().filter(F.col("count") > 1).count()
        if dupes:
            raise ValueError(f"{table} contains {dupes} duplicated {key} values after load.")


class DatabricksSilverShipmentDEPipeline:
    def __init__(self, spark: SparkSession = None):
        self.spark = spark or SparkSession.builder.appName("DatabricksSilverShipmentDEPipelineV1").getOrCreate()
        self.logger = LogFactory.get_logger()
        self.loader = ShipmentSilverLoader(self.spark, self.logger)

    def run(self) -> None:
        self.logger.info(f"Starting {ShipmentPipelineConfig.PIPELINE_NAME}")
        self.loader.ensure_new_columns()
        target_columns = self.spark.table(ShipmentPipelineConfig.SILVER_TABLE).columns
        bronze_df = self.spark.table(ShipmentPipelineConfig.BRONZE_TABLE)
        silver_df = ShipmentTransformations.build_silver(bronze_df, target_columns)
        self.loader.merge(silver_df)
        self.loader.validate_no_duplicates()
        self.logger.info(f"Completed {ShipmentPipelineConfig.PIPELINE_NAME}")


if __name__ == "__main__":
    DatabricksSilverShipmentDEPipeline().run()
