"""
Author: AAVA
Description: PySpark pytest unit tests for the KAN-6 sl_shipment Silver load
             (DI_Databricks_Silver_DE_Pipeline/Databricks_Silver_Shipment_Load_Procedure_1.sql).
             The staging and dedupe queries are extracted from the procedure file and executed against
             local temp views, so the tests exercise the exact SQL that is deployed.
Version: 1
"""

import re
from pathlib import Path

import pytest

pyspark = pytest.importorskip("pyspark")
from pyspark.sql import SparkSession  # noqa: E402

PROC_FILE = (
    Path(__file__).resolve().parents[1]
    / "DI_Databricks_Silver_DE_Pipeline"
    / "Databricks_Silver_Shipment_Load_Procedure_1.sql"
)


def extract(tag: str) -> str:
    text = PROC_FILE.read_text()
    match = re.search(rf"-- BEGIN_{tag}\n(.*?)-- END_{tag}", text, re.S)
    assert match, f"{tag} markers not found"
    return match.group(1)


def staging_query() -> str:
    return extract("STAGING_QUERY").replace("workspace.bronze.bz_shipment", "bz_shipment")


def dedupe_select() -> str:
    sql = extract("DEDUPE_QUERY").replace("workspace.silver.sl_shipment", "sl_shipment")
    return sql.replace("INSERT OVERWRITE TABLE sl_shipment", "").rstrip().rstrip(";")


@pytest.fixture(scope="session")
def spark():
    session = (
        SparkSession.builder.master("local[2]")
        .appName("silver-shipment-unit-tests")
        .config("spark.sql.shuffle.partitions", "1")
        .getOrCreate()
    )
    yield session
    session.stop()


COLS = ["shipment_id", "shipment_state", "carrier_id", "last_updated_ts", "destination"]


def bronze(spark, rows):
    spark.createDataFrame(rows, "shipment_id string, shipment_state string, carrier_id string, last_updated_ts string, destination string").selectExpr(
        "shipment_id", "shipment_state", "carrier_id", "CAST(last_updated_ts AS TIMESTAMP) AS last_updated_ts", "destination"
    ).createOrReplaceTempView("bz_shipment")


def run_staging(spark, rows):
    bronze(spark, rows)
    return {r["shipment_id"]: r for r in spark.sql(staging_query()).collect()}


@pytest.mark.parametrize(
    "state,expected",
    [("D", "DELIVERED"), ("T", "IN_TRANSIT"), ("P", "PENDING"), ("X", "CANCELLED"), ("Z", "UNKNOWN"), ("", "UNKNOWN"), (None, "UNKNOWN")],
)
def test_delivery_status_mapping(spark, state, expected):
    out = run_staging(spark, [("S1", state, "dhl", "2024-01-01 00:00:00", "NYC")])
    assert out["S1"]["delivery_status"] == expected


def test_carrier_code_trimmed_and_uppercased(spark):
    out = run_staging(
        spark,
        [
            ("S1", "D", "  dhl ", "2024-01-01 00:00:00", "A"),
            ("S2", "D", "Fedex", "2024-01-01 00:00:00", "B"),
            ("S3", "D", None, "2024-01-01 00:00:00", "C"),
        ],
    )
    assert out["S1"]["carrier_code"] == "DHL"
    assert out["S2"]["carrier_code"] == "FEDEX"
    assert out["S3"]["carrier_code"] is None


def test_staging_keeps_latest_record_per_shipment_id(spark):
    out = run_staging(
        spark,
        [
            ("S1", "P", "dhl", "2024-01-01 00:00:00", "old"),
            ("S1", "D", "dhl", "2024-03-01 00:00:00", "new"),
            ("S1", "T", "dhl", "2024-02-01 00:00:00", "mid"),
        ],
    )
    assert list(out) == ["S1"]
    assert out["S1"]["destination"] == "new"
    assert out["S1"]["delivery_status"] == "DELIVERED"


def test_staging_is_deterministic_on_timestamp_ties(spark):
    rows = [
        ("S1", "P", "dhl", "2024-01-01 00:00:00", "a"),
        ("S1", "D", "dhl", "2024-01-01 00:00:00", "b"),
    ]
    first = run_staging(spark, rows)["S1"]["destination"]
    second = run_staging(spark, list(reversed(rows)))["S1"]["destination"]
    assert first == second


def test_staging_null_last_updated_ts_loses_and_null_shipment_id_is_dropped(spark):
    out = run_staging(
        spark,
        [
            ("S1", "P", "dhl", None, "null_ts"),
            ("S1", "D", "dhl", "2024-01-01 00:00:00", "real_ts"),
            (None, "D", "dhl", "2024-01-01 00:00:00", "no_id"),
        ],
    )
    assert list(out) == ["S1"]
    assert out["S1"]["destination"] == "real_ts"


def test_staging_preserves_existing_columns(spark):
    bronze(spark, [("S1", "D", "dhl", "2024-01-01 00:00:00", "NYC")])
    df = spark.sql(staging_query())
    assert set(COLS).issubset(set(df.columns))
    assert {"delivery_status", "carrier_code"}.issubset(set(df.columns))


def test_dedupe_removes_legacy_duplicates_keeps_latest_and_null_ids(spark):
    spark.createDataFrame(
        [
            ("S1", "2024-01-01 00:00:00", "first"),
            ("S1", "2024-03-01 00:00:00", "latest"),
            ("S2", "2024-01-01 00:00:00", "only"),
            (None, "2024-01-01 00:00:00", "null_a"),
            (None, "2024-02-01 00:00:00", "null_b"),
        ],
        "shipment_id string, last_updated_ts string, destination string",
    ).selectExpr("shipment_id", "CAST(last_updated_ts AS TIMESTAMP) AS last_updated_ts", "destination").createOrReplaceTempView(
        "sl_shipment"
    )
    rows = spark.sql(dedupe_select()).collect()
    kept = sorted(r["destination"] for r in rows)
    assert kept == ["latest", "null_a", "null_b", "only"]
    assert [r["shipment_id"] for r in rows].count("S1") == 1
