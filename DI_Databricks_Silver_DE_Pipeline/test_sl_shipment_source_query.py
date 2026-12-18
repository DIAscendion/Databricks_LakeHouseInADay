"""Validates the sl_shipment source query of Databricks_Silver_DE_Pipeline_4.sql (KAN-6) using DuckDB."""
import pathlib
import re

import duckdb
import pytest

SQL_FILE = pathlib.Path(__file__).parent / "Databricks_Silver_DE_Pipeline_4.sql"


def _source_query() -> str:
    text = SQL_FILE.read_text()
    match = re.search(r"-- BEGIN_SOURCE_QUERY(.*?)-- END_SOURCE_QUERY", text, re.S)
    assert match, "source query markers not found"
    return match.group(1).replace("workspace.bronze.bz_shipment", "bz_shipment")


@pytest.fixture()
def con():
    c = duckdb.connect()
    c.execute(
        "CREATE TABLE bz_shipment (shipment_id VARCHAR, shipment_state VARCHAR, carrier_id VARCHAR, "
        "last_updated_ts TIMESTAMP, other_col VARCHAR)"
    )
    return c


def _run(con):
    return con.execute(_source_query()).fetchall(), [d[0] for d in con.description]


def test_delivery_status_mapping(con):
    con.execute(
        "INSERT INTO bz_shipment VALUES "
        "('1','D','a','2024-01-01',NULL),('2','T','a','2024-01-01',NULL),('3','P','a','2024-01-01',NULL),"
        "('4','X','a','2024-01-01',NULL),('5','Z','a','2024-01-01',NULL),('6',NULL,'a','2024-01-01',NULL),"
        "('7','d','a','2024-01-01',NULL)"
    )
    rows, cols = _run(con)
    got = {r[cols.index("shipment_id")]: r[cols.index("delivery_status")] for r in rows}
    assert got == {
        "1": "DELIVERED", "2": "IN_TRANSIT", "3": "PENDING", "4": "CANCELLED",
        "5": "UNKNOWN", "6": "UNKNOWN", "7": "UNKNOWN",
    }


def test_carrier_code_trim_and_upper(con):
    con.execute("INSERT INTO bz_shipment VALUES ('1','D','  fedex ','2024-01-01',NULL),('2','D',NULL,'2024-01-01',NULL)")
    rows, cols = _run(con)
    got = {r[cols.index("shipment_id")]: r[cols.index("carrier_code")] for r in rows}
    assert got == {"1": "FEDEX", "2": None}


def test_keeps_latest_record_per_shipment(con):
    con.execute(
        "INSERT INTO bz_shipment VALUES "
        "('1','P','ups','2024-01-01',NULL),('1','D','ups','2024-03-01',NULL),('1','T','ups','2024-02-01',NULL),"
        "('2','P','dhl','2024-01-01',NULL),('2','X','dhl',NULL,NULL)"
    )
    rows, cols = _run(con)
    assert len(rows) == 2
    got = {r[cols.index("shipment_id")]: r[cols.index("delivery_status")] for r in rows}
    assert got == {"1": "DELIVERED", "2": "PENDING"}


def test_existing_columns_pass_through_and_null_ids_excluded(con):
    con.execute("INSERT INTO bz_shipment VALUES ('1','D','a','2024-01-01','keep'),(NULL,'D','a','2024-01-01','x')")
    rows, cols = _run(con)
    assert len(rows) == 1
    assert rows[0][cols.index("other_col")] == "keep"
    assert {"shipment_id", "shipment_state", "carrier_id", "last_updated_ts"} <= set(cols)
