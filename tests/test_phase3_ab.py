"""Reproduce the integrated SQL contract on the dedicated A/B database."""

import json
import os
from contextlib import closing, contextmanager
from datetime import date
from decimal import Decimal

import pyodbc
import pytest

from database.admin.prepare_test_database import AB_TEST_TARGET, ROOT, execute

pytestmark = pytest.mark.skipif(
    os.environ.get("TEABAR_TEST_DB") != AB_TEST_TARGET,
    reason="Requires the dedicated Phase 3 A/B database",
)
SQL = ROOT / "database/phase3/role-b"


def run_script(conn, name):
    log = []
    execute(conn, (SQL / name).read_text(encoding="utf-8-sig"), name, log)
    return [entry["result"] for line in log if "result" in (entry := json.loads(line))]


def run(conn, sql, *params):
    with closing(conn.cursor()) as cursor:
        results = []
        cursor.execute(sql, *params)
        while True:
            if cursor.description:
                results.append([tuple(row) for row in cursor.fetchall()])
            if not cursor.nextset():
                return results


@contextmanager
def as_user(conn, user):
    run(conn, "EXECUTE AS USER = ?", user)
    try:
        yield
    finally:
        run(conn, "REVERT")


def stock(conn):
    return tuple(
        row[0] for row in run(
            conn, "SELECT stock FROM dbo.Ingredient WHERE ingredient_id IN ('B3TP','B3TQ') ORDER BY ingredient_id"
        )[0]
    )


def order(conn, order_id):
    return run(conn, "SELECT status, stock_state, total_amount FROM dbo.SalesOrder WHERE order_id=?", order_id)[0]


def points(conn):
    return run(conn, "SELECT points FROM dbo.Member WHERE member_id='M001'")[0][0][0]


@pytest.fixture()
def ab_fixture(dbo):
    run_script(dbo, "fixture_reset.sql")
    run_script(dbo, "fixture_setup.sql")
    try:
        yield dbo
    finally:
        run_script(dbo, "fixture_reset.sql")


@pytest.fixture()
def writer(cfg):
    # An independent autocommit connection makes a missing internal commit observable.
    with closing(pyodbc.connect(cfg.connection_string("teabar-pytest-ab-writer"), autocommit=True)) as conn:
        run(conn, "SET ARITHABORT ON")
        yield conn


@pytest.mark.parametrize("script, expected_cases", [
    ("verify_audit.sql", 10),
    ("verify_restock.sql", 7),
    ("verify_queries.sql", 3),
    ("verify_ab_integration.sql", 4),
])
def test_ab_native_sql(ab_fixture, script, expected_cases):
    rows = run_script(ab_fixture, script)
    passed = [row["test_case"] for row in rows if row.get("outcome") == "PASS"]
    assert len(passed) == expected_cases
    print(", ".join(passed))
    if script == "verify_queries.sql":
        ranking = [(row["sales_rank"], row["product_id"], row["cups_sold"], row["sales_amount"])
                   for row in rows if "sales_rank" in row]
        daily = [(row["sale_date"], row["order_count"], row["sales_amount"], row["running_sales_amount"])
                 for row in rows if "running_sales_amount" in row]
        moving = [(row["sale_date"], row["moving_average_3d"]) for row in rows if "moving_average_3d" in row]
        assert ranking == [(1, "B3TP", 4, "45.00"), (1, "B3TQ", 3, "45.00")]
        assert daily == [
            ("2090-01-02", 1, "30.00", "30.00"), ("2090-01-03", 0, "0.00", "30.00"),
            ("2090-01-04", 2, "60.00", "90.00"), ("2090-01-20", 0, "0.00", "0.00"),
        ]
        assert moving == [("2090-01-02", "14.00"), ("2090-01-03", "14.00"),
                          ("2090-01-04", "30.00"), ("2090-01-20", "0.00")]


def test_ab_paid_completion_commits_stock_audit_points_and_discount(ab_fixture, writer):
    reader = ab_fixture
    initial_points = points(reader)
    run(reader, "UPDATE dbo.ProductCategory SET discount_rate=0.80 WHERE category_id='B3TG'")
    items = [{"item_id": "B3TCP", "product_id": "B3TP", "quantity": 2},
             {"item_id": "B3TCQ", "product_id": "B3TQ", "quantity": 1}]
    specs = [{"item_id": row["item_id"], "spec_id": spec} for row in items for spec in ("S001", "S004", "S007")]
    try:
        with as_user(writer, "web_member_a"):
            run(writer, "EXEC teabar_api.usp_PlacePaidOrderJson ?,?,?,N'[]',1",
                "B3TSALE", json.dumps(items), json.dumps(specs))
        assert order(reader, "B3TSALE") == [("排队中", "待扣减", 25)]
        assert stock(reader) == (10, 8)
        assert points(reader) == initial_points
        assert run(reader, """
            SELECT i.item_id, i.sub_amount, i.paid_amount, s.ingredient_id, s.amount
            FROM dbo.OrderItem AS i JOIN dbo.OrderItemIngredient AS s ON s.item_id=i.item_id
            WHERE i.order_id='B3TSALE' ORDER BY i.item_id
        """)[0] == [("B3TCP", 20, 16, "B3TP", 2), ("B3TCQ", 10, 9, "B3TQ", 1)]
        run(reader, "UPDATE dbo.SalesOrder SET order_time='2090-02-01T23:59:59' WHERE order_id='B3TSALE'")
        with as_user(writer, "web_manager"):
            for status in ("制作中", "待取餐", "已完成"):
                run(writer, "EXEC teabar_api.usp_AdvanceOrder 'B3TSALE', ?", status)
            with pytest.raises(pyodbc.Error, match="52103"):
                run(writer, "EXEC teabar_api.usp_AdvanceOrder 'B3TSALE', N'已完成'")
            ranking, daily, moving = run(writer, "EXEC teabar_api.usp_SalesWindows '20900201','20900201'")
            summary = run(writer, """
                SELECT product_id, total_sales FROM teabar_api.fn_SalesSummary('20900201','20900201')
                ORDER BY product_id
            """)[0]
        assert order(reader, "B3TSALE") == [("已完成", "已扣减", 25)]
        assert stock(reader) == (8, 7)
        assert points(reader) == initial_points + 25
        assert run(reader, """
            SELECT ingredient_id, stock_before, stock_after, stock_delta, operation, actor_user,
                   IIF(original_login=ORIGINAL_LOGIN(),1,0), employee_id
            FROM dbo.StockAudit WHERE reference_id='B3TSALE' ORDER BY ingredient_id
        """)[0] == [("B3TP", 10, 8, -2, "订单扣减", "web_manager", 1, None),
                    ("B3TQ", 8, 7, -1, "订单扣减", "web_manager", 1, None)]
        assert [(row[0], row[1], row[3], row[4]) for row in ranking] == [
            (1, "B3TP", 2, 16), (2, "B3TQ", 1, 9)
        ]
        assert summary == [("B3TP", 16), ("B3TQ", 9)]
        assert daily == [(date(2090, 2, 1), 1, 25, 25)]
        assert moving == [(date(2090, 2, 1), 25, Decimal("8.33"))]
        print("付款 P/Q=10/8，实付 25；完成 P/Q=8/7，积分 +25，审计 2 条")
    finally:
        run(reader, "UPDATE dbo.Member SET points=? WHERE member_id='M001'", initial_points)


def test_ab_refunds_commit_only_the_legacy_stock_return(ab_fixture, writer):
    reader = ab_fixture
    initial_points = points(reader)
    run(reader, "UPDATE dbo.SalesOrder SET status=N'排队中' WHERE order_id='B3TOOLD'")
    specs = [{"item_id": "B3TREFIT", "spec_id": spec} for spec in ("S001", "S004", "S007")]
    with as_user(writer, "web_member_a"):
        run(writer, "EXEC teabar_api.usp_PlacePaidOrderJson ?,?,?,N'[]',1", "B3TREFUND",
            '[{"item_id":"B3TREFIT","product_id":"B3TP","quantity":2}]', json.dumps(specs))
    with as_user(writer, "web_manager"):
        run(writer, "EXEC teabar_api.usp_RefundOrder 'B3TREFUND'")
        assert order(reader, "B3TREFUND") == [("已取消", "无需扣减", 18)]
        assert stock(reader) == (10, 8)
        run(writer, "EXEC teabar_api.usp_RefundOrder 'B3TOOLD'")
        with pytest.raises(pyodbc.Error, match="52106"):
            run(writer, "EXEC teabar_api.usp_RefundOrder 'B3TOOLD'")
    assert order(reader, "B3TOOLD") == [("已取消", "已返库", 10)]
    assert stock(reader) == (11, 8)
    assert points(reader) == initial_points
    assert run(reader, """
        SELECT reference_id, ingredient_id, operation, stock_delta FROM dbo.StockAudit
        WHERE reference_id IN ('B3TREFUND','B3TOOLD')
    """)[0] == [("B3TOOLD", "B3TP", "订单退款", 1)]
    print("新单退款 P/Q=10/8；旧单按快照返库 P/Q=11/8，仅一条退款审计，积分不变")


def test_ab_injected_order_error_rolls_back_in_another_session(ab_fixture, writer):
    reader = ab_fixture
    initial_points = points(reader)
    run(reader, """
        CREATE TRIGGER dbo.trg_B3T_AbortCommittedOrder ON dbo.SalesOrder AFTER UPDATE AS
        BEGIN
            IF EXISTS (SELECT 1 FROM inserted WHERE order_id='B3TO' AND status=N'已完成')
               AND (SELECT COUNT(*) FROM dbo.StockAudit
                    WHERE reference_id='B3TO' AND operation=N'订单扣减')=2
               AND (SELECT stock FROM dbo.Ingredient WHERE ingredient_id='B3TP')=8
               AND (SELECT stock FROM dbo.Ingredient WHERE ingredient_id='B3TQ')=7
                THROW 52962, N'已观察到扣库和审计，测试中止。', 1;
        END;
    """)
    try:
        with as_user(writer, "web_manager"), pytest.raises(pyodbc.Error, match="52962"):
            run(writer, "EXEC teabar_api.usp_AdvanceOrder 'B3TO',N'已完成'")
        assert run(writer, "SELECT @@TRANCOUNT")[0] == [(0,)]
        assert stock(reader) == (10, 8)
        assert order(reader, "B3TO") == [("待取餐", "待扣减", 30)]
        assert points(reader) == initial_points
        assert run(reader, "SELECT COUNT(*) FROM dbo.StockAudit WHERE reference_id='B3TO'")[0] == [(0,)]
        print("扣库与审计已写入后注入 52962，另一会话仍见 P/Q=10/8、待取餐、原积分、无审计")
    finally:
        run(reader, "DROP TRIGGER dbo.trg_B3T_AbortCommittedOrder")


def test_ab_restock_commits_with_caller_implicit_transactions(ab_fixture, writer):
    reader = ab_fixture
    with as_user(writer, "web_manager"):
        try:
            assert run(writer, """
                DECLARE @lines teabar_api.RestockLines;
                INSERT @lines VALUES ('B3TP', 2), ('B3TP', 3);
                SET IMPLICIT_TRANSACTIONS ON;
                IF @@TRANCOUNT <> 0 THROW 52961, N'调用前已有事务。', 1;
                EXEC teabar_api.usp_ReceiveRestock 'B3TRIMP', @lines;
                SELECT @@TRANCOUNT, @@OPTIONS & 2;
            """)[-1] == [(0, 2)]
        finally:
            run(writer, "IF @@TRANCOUNT > 0 ROLLBACK; SET IMPLICIT_TRANSACTIONS OFF")
        with pytest.raises(pyodbc.Error, match="52957"):
            run(writer, """
                DECLARE @lines teabar_api.RestockLines;
                INSERT @lines VALUES ('B3TP', 5);
                EXEC teabar_api.usp_ReceiveRestock 'B3TRIMP', @lines;
            """)
    assert stock(reader) == (15, 8)
    assert run(reader, """
        SELECT r.status, IIF(r.received_at IS NOT NULL,1,0), i.ingredient_id, i.quantity
        FROM dbo.RestockOrder AS r JOIN dbo.RestockItem AS i ON i.restock_id=r.restock_id
        WHERE r.restock_id='B3TRIMP'
    """)[0] == [("已入库", 1, "B3TP", 5)]
    assert run(reader, """
        SELECT operation, stock_before, stock_after, actor_user
        FROM dbo.StockAudit WHERE reference_id='B3TRIMP'
    """)[0] == [("补货入库", 10, 15, "web_manager")]
    assert run(reader, """
        SELECT operation, stock_before, stock_after FROM teabar_api.vw_RestockHistory WHERE reference_id='B3TRIMP'
    """)[0] == [("补货入库", 10, 15)]
    print("隐式事务设置保持开启，已提交 P/Q=15/8，入库审计 1 条；重复入库被拒绝")


@pytest.mark.parametrize("outer_transaction", [False, True], ids=["standalone", "caller-owned"])
def test_ab_completion_with_caller_implicit_transactions(ab_fixture, writer, outer_transaction):
    reader = ab_fixture
    initial_points = points(reader)
    try:
        with as_user(writer, "web_manager"):
            try:
                if outer_transaction:
                    run(writer, "BEGIN TRANSACTION")
                run(writer, "SET IMPLICIT_TRANSACTIONS ON")
                assert run(writer, """
                    EXEC teabar_api.usp_AdvanceOrder 'B3TO',N'已完成';
                    SELECT @@TRANCOUNT, @@OPTIONS & 2;
                """)[-1] == [(int(outer_transaction), 2)]
                if outer_transaction:
                    run(writer, "ROLLBACK TRANSACTION")
            finally:
                run(writer, "IF @@TRANCOUNT > 0 ROLLBACK; SET IMPLICIT_TRANSACTIONS OFF")

        expected = (("待取餐", "待扣减", 30), (10, 8), 0, 0) if outer_transaction else (
            ("已完成", "已扣减", 30), (8, 7), 30, 2
        )
        order_row, inventory, added_points, audit_rows = expected
        assert order(reader, "B3TO") == [order_row]
        assert stock(reader) == inventory
        assert points(reader) == initial_points + added_points
        assert run(reader, """
            SELECT COUNT(*) FROM dbo.StockAudit WHERE reference_id='B3TO' AND operation=N'订单扣减'
        """)[0] == [(audit_rows,)]
    finally:
        run(reader, "UPDATE dbo.Member SET points=? WHERE member_id='M001'", initial_points)
