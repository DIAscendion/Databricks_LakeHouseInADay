"""
Author: AAVA
Description: Unit tests (KAN-4) for the sl_shipment source query embedded in
             DI_Databricks_Silver_DE_Pipeline/Databricks_Silver_Shipment_DE_Pipeline_1.sql.
             The query uses only ANSI constructs (CASE, TRIM, UPPER, ROW_NUMBER), so it is
             executed against an in-memory SQLite database.
Version: 1
"""

import pathlib
import re
import sqlite3

import pytest

PIPELINE_SQL = (
    pathlib.Path(__file__).resolve().parents[1]
    / "DI_Databricks_Silver_DE_Pipeline"
    / "Databricks_Silver_Shipment_DE_Pipeline_1.sql"
)


def load_source_query() -> str:
    text = PIPELINE_SQL.read_text()
    match = re.search(r"-- BEGIN:SOURCE_QUERY(.*?)-- END:SOURCE_QUERY", text, re.S)
    assert match, "source query markers not found"
    return match.group(1).replace("workspace.bronze.bz_shipment", "bz_shipment")


@pytest.fixture
def conn():
    c = sqlite3.connect(":memory:")
    c.execute(
        "CREATE TABLE bz_shipment (shipment_id TEXT, shipment_state TEXT, carrier_id TEXT, last_updated_ts TEXT)"
    )
    yield c
    c.close()


def run(conn, rows):
    conn.executemany("INSERT INTO bz_shipment VALUES (?, ?, ?, ?)", rows)
    cur = conn.execute(load_source_query())
    cols = [d[0] for d in cur.description]
    return {r[0]: dict(zip(cols, r)) for r in cur.fetchall()}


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
def test_delivery_status_mapping(conn, state, expected):
    out = run(conn, [("S1", state, "UPS", "2024-01-01 00:00:00")])
    assert out["S1"]["delivery_status"] == expected


@pytest.mark.parametrize(
    "carrier,expected",
    [
        ("  ups ", "UPS"),
        ("fedEx", "FEDEX"),
        ("DHL", "DHL"),
        (None, None),
    ],
)
def test_carrier_code_trim_and_upper(conn, carrier, expected):
    out = run(conn, [("S1", "D", carrier, "2024-01-01 00:00:00")])
    assert out["S1"]["carrier_code"] == expected


def test_original_carrier_id_is_preserved(conn):
    out = run(conn, [("S1", "D", "  ups ", "2024-01-01 00:00:00")])
    assert out["S1"]["carrier_id"] == "  ups "


def test_latest_record_retained_per_shipment(conn):
    out = run(
        conn,
        [
            ("S1", "P", "ups", "2024-01-01 08:00:00"),
            ("S1", "D", "fedex", "2024-01-03 08:00:00"),
            ("S1", "T", "dhl", "2024-01-02 08:00:00"),
            ("S2", "X", "ups", "2024-02-01 00:00:00"),
        ],
    )
    assert len(out) == 2
    assert out["S1"]["last_updated_ts"] == "2024-01-03 08:00:00"
    assert out["S1"]["delivery_status"] == "DELIVERED"
    assert out["S1"]["carrier_code"] == "FEDEX"


def test_no_duplicate_shipment_ids(conn):
    rows = [("S%d" % (i % 3), "P", "ups", "2024-01-%02d 00:00:00" % (i + 1)) for i in range(9)]
    conn.executemany("INSERT INTO bz_shipment VALUES (?, ?, ?, ?)", rows)
    ids = [r[0] for r in conn.execute(load_source_query()).fetchall()]
    assert len(ids) == len(set(ids)) == 3


def test_null_timestamp_loses_to_real_timestamp(conn):
    out = run(
        conn,
        [
            ("S1", "P", "ups", None),
            ("S1", "D", "ups", "2024-01-01 00:00:00"),
        ],
    )
    assert out["S1"]["delivery_status"] == "DELIVERED"


def test_null_shipment_id_is_excluded(conn):
    out = run(conn, [(None, "D", "ups", "2024-01-01 00:00:00"), ("S1", "D", "ups", "2024-01-01 00:00:00")])
    assert list(out) == ["S1"]
