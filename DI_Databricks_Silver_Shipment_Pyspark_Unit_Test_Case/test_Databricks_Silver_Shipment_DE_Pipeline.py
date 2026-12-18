"""
Author: AAVA
Created on:
Description: Pytest unit tests for DI_Databricks_Silver_DE_Pipeline/Databricks_Silver_Shipment_DE_Pipeline_1.py (Jira KAN-4).
Version: 1
Updated on:
"""

import importlib.util
import pathlib
import sys
import types

import pytest
from pyspark.sql import SparkSession
from pyspark.sql import functions as F
from pyspark.sql import types as T

# The pipeline imports delta.tables at module level; stub it when delta-spark is not installed
# (the transformations under test do not need Delta).
if importlib.util.find_spec("delta") is None:
    delta_pkg = types.ModuleType("delta")
    delta_tables = types.ModuleType("delta.tables")
    delta_tables.DeltaTable = object
    delta_pkg.tables = delta_tables
    sys.modules["delta"] = delta_pkg
    sys.modules["delta.tables"] = delta_tables

PIPELINE_PATH = (
    pathlib.Path(__file__).resolve().parents[1]
    / "DI_Databricks_Silver_DE_Pipeline"
    / "Databricks_Silver_Shipment_DE_Pipeline_1.py"
)
spec = importlib.util.spec_from_file_location("shipment_pipeline", PIPELINE_PATH)
pipeline = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pipeline)

ShipmentTransformations = pipeline.ShipmentTransformations


@pytest.fixture(scope="session")
def spark():
    # Other test modules may leave behind a session configured with the Delta catalog; start from a clean one.
    existing = SparkSession.getActiveSession()
    if existing is not None:
        existing.stop()
    spark = (
        SparkSession.builder.master("local[2]")
        .appName("silver-shipment-unit-tests")
        .config("spark.sql.shuffle.partitions", "1")
        .config("spark.sql.session.timeZone", "UTC")
        .getOrCreate()
    )
    yield spark
    spark.stop()


BRONZE_SCHEMA = T.StructType(
    [
        T.StructField("shipment_id", T.StringType()),
        T.StructField("shipment_state", T.StringType()),
        T.StructField("carrier_id", T.StringType()),
        T.StructField("last_updated_ts", T.StringType()),
        T.StructField("origin", T.StringType()),
    ]
)


def bronze(spark, rows):
    return spark.createDataFrame(rows, BRONZE_SCHEMA).withColumn("last_updated_ts", F.to_timestamp("last_updated_ts"))


@pytest.mark.parametrize(
    "state,expected",
    [
        ("D", "DELIVERED"),
        ("T", "IN_TRANSIT"),
        ("P", "PENDING"),
        ("X", "CANCELLED"),
        ("Z", "UNKNOWN"),
        ("d", "UNKNOWN"),
        ("", "UNKNOWN"),
        (None, "UNKNOWN"),
    ],
)
def test_delivery_status_mapping(spark, state, expected):
    df = spark.createDataFrame([(state,)], "shipment_state string")
    result = df.select(ShipmentTransformations.delivery_status().alias("v")).first()["v"]
    assert result == expected


@pytest.mark.parametrize(
    "carrier,expected",
    [("  fedex ", "FEDEX"), ("Ups", "UPS"), ("DHL", "DHL"), (None, None)],
)
def test_carrier_code_trim_and_upper(spark, carrier, expected):
    df = spark.createDataFrame([(carrier,)], "carrier_id string")
    result = df.select(ShipmentTransformations.carrier_code().alias("v")).first()["v"]
    assert result == expected


def test_keep_latest_per_shipment_retains_latest_not_first(spark):
    df = bronze(
        spark,
        [
            ("S1", "P", "ups", "2024-01-01 10:00:00", "A"),
            ("S1", "D", "ups", "2024-01-03 10:00:00", "B"),
            ("S1", "T", "ups", "2024-01-02 10:00:00", "C"),
            ("S2", "P", "dhl", "2024-02-01 00:00:00", "D"),
        ],
    )
    rows = {r["shipment_id"]: r for r in ShipmentTransformations.keep_latest_per_shipment(df).collect()}
    assert set(rows) == {"S1", "S2"}
    assert rows["S1"]["shipment_state"] == "D"
    assert rows["S1"]["origin"] == "B"


def test_keep_latest_per_shipment_nulls_rank_last_and_null_keys_dropped(spark):
    df = bronze(
        spark,
        [
            ("S1", "P", "ups", None, "A"),
            ("S1", "T", "ups", "2024-01-01 00:00:00", "B"),
            (None, "D", "ups", "2024-01-01 00:00:00", "C"),
        ],
    )
    rows = ShipmentTransformations.keep_latest_per_shipment(df).collect()
    assert len(rows) == 1
    assert rows[0]["origin"] == "B"


def test_build_silver_adds_columns_preserves_existing_and_has_unique_keys(spark):
    df = bronze(
        spark,
        [
            ("S1", "P", " fedex", "2024-01-01 10:00:00", "A"),
            ("S1", "D", " fedex", "2024-01-02 10:00:00", "B"),
            ("S2", "Q", "ups ", "2024-01-01 10:00:00", "C"),
        ],
    )
    target_columns = ["shipment_id", "shipment_state", "carrier_id", "last_updated_ts", "origin", "delivery_status", "carrier_code", "silver_only_col"]
    result = ShipmentTransformations.build_silver(df, target_columns)

    # Silver-only columns are not fabricated; every other target column is kept with its original name
    assert result.columns == target_columns[:-1]
    out = {r["shipment_id"]: r for r in result.collect()}
    assert result.count() == len(out) == 2
    assert out["S1"]["delivery_status"] == "DELIVERED"
    assert out["S1"]["carrier_code"] == "FEDEX"
    assert out["S1"]["carrier_id"] == " fedex"  # existing column unchanged
    assert out["S2"]["delivery_status"] == "UNKNOWN"
    assert out["S2"]["carrier_code"] == "UPS"
