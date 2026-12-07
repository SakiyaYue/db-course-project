"""Phase 3 A database integration checks against the isolated Test database."""
from decimal import Decimal
import secrets

import pytest


def token(client):
    return client.get("/api/csrf").get_json()["csrf_token"]


def order(client, product="P001", quantity=1, payment=True):
    return client.post(
        "/api/orders",
        json={
            "items": [{
                "product_id": product, "quantity": quantity,
                "specs": ["S007", "S004", "S001"], "addons": [],
            }],
            "payment_succeeded": payment,
        },
        headers={"X-CSRF-Token": token(client)},
    )


def complete(client, order_id, status):
    return client.post(
        f"/api/work/orders/{order_id}/advance",
        json={"next_status": status},
        headers={"X-CSRF-Token": token(client)},
    )


def test_phase3_database_functions(dbo):
    assert dbo.execute("SELECT teabar_api.fn_OrderReduction(34.99)").fetchval() == Decimal("0.00")
    assert dbo.execute("SELECT teabar_api.fn_OrderReduction(35.00)").fetchval() == Decimal("5.00")
    assert dbo.execute("SELECT teabar_api.fn_ReorderQty('MISSING-A',105.00)").fetchval() is None
    assert dbo.execute("SELECT teabar_api.fn_ReorderQty('I001', -1)").fetchval() is None
    stock = dbo.execute("SELECT stock FROM dbo.Ingredient WHERE ingredient_id='I001'").fetchval()
    assert dbo.execute("SELECT teabar_api.fn_ReorderQty('I001', ?)", stock).fetchval() == Decimal("0.00")
    row = dbo.execute(
        "SELECT discount_rate,product_discount,discounted_amount "
        "FROM teabar_api.fn_LineDiscount(50,1,0.8)"
    ).fetchone()
    assert tuple(row) == (Decimal("0.800000"), Decimal("10.00"), Decimal("40.00"))


def test_payment_defers_stock_and_completion_deducts_snapshot(client, login, dbo):
    login("guesta")
    before = dict(dbo.execute("SELECT ingredient_id,stock FROM dbo.Ingredient").fetchall())
    response = order(client, quantity=2)
    assert response.status_code == 201, response.get_data(as_text=True)
    order_id = response.get_json()["order_id"]
    assert dict(dbo.execute("SELECT ingredient_id,stock FROM dbo.Ingredient").fetchall()) == before
    assert dbo.execute(
        "SELECT stock_state FROM dbo.SalesOrder WHERE order_id=?", order_id
    ).fetchval() == "待扣减"
    demand = dict(dbo.execute(
        "SELECT ingredient_id,SUM(amount) FROM dbo.OrderItemIngredient "
        "WHERE item_id IN (SELECT item_id FROM dbo.OrderItem WHERE order_id=?) GROUP BY ingredient_id",
        order_id,
    ).fetchall())
    login("clerk1")
    assert complete(client, order_id, "制作中").status_code == 200
    assert complete(client, order_id, "待取餐").status_code == 200
    assert complete(client, order_id, "已完成").status_code == 200
    after = dict(dbo.execute("SELECT ingredient_id,stock FROM dbo.Ingredient").fetchall())
    assert all(after[key] == value - demand.get(key, 0) for key, value in before.items())
    assert dbo.execute(
        "SELECT stock_state FROM dbo.SalesOrder WHERE order_id=?", order_id
    ).fetchval() == "已扣减"
    assert complete(client, order_id, "已完成").status_code == 409
    assert dict(dbo.execute("SELECT ingredient_id,stock FROM dbo.Ingredient").fetchall()) == after


def test_completion_failure_rolls_back_stock_status_and_points(client, login, dbo):
    login("membera")
    response = order(client)
    assert response.status_code == 201, response.get_data(as_text=True)
    order_id = response.get_json()["order_id"]
    dbo.execute("UPDATE dbo.SalesOrder SET status=N'待取餐' WHERE order_id=?", order_id)
    stocks = tuple(dbo.execute("SELECT ingredient_id,stock FROM dbo.Ingredient ORDER BY ingredient_id"))
    points = dbo.execute("SELECT points FROM dbo.Member WHERE member_id='M001'").fetchval()
    trigger = "tr_phase3_" + secrets.token_hex(6)
    try:
        dbo.execute(f"""CREATE TRIGGER dbo.{trigger} ON dbo.SalesOrder AFTER UPDATE AS
            BEGIN IF EXISTS(SELECT 1 FROM inserted WHERE order_id='{order_id}' AND status=N'已完成')
                THROW 52977,N'synthetic rollback test',1; END""")
        login("clerk1")
        failed = complete(client, order_id, "已完成")
        assert failed.status_code == 409
        assert dbo.execute("SELECT COUNT(*) FROM dbo.StockAudit WHERE reference_id=?", order_id).fetchval() == 0
        assert dbo.execute("SELECT status FROM dbo.SalesOrder WHERE order_id=?", order_id).fetchval() == "待取餐"
        assert dbo.execute("SELECT stock_state FROM dbo.SalesOrder WHERE order_id=?", order_id).fetchval() == "待扣减"
        assert tuple(dbo.execute("SELECT ingredient_id,stock FROM dbo.Ingredient ORDER BY ingredient_id")) == stocks
        assert dbo.execute("SELECT points FROM dbo.Member WHERE member_id='M001'").fetchval() == points
    finally:
        dbo.execute(f"DROP TRIGGER IF EXISTS dbo.{trigger}")


def test_clerk_inventory_write_records_adjustment_audit(client, login, dbo):
    login("clerk1")
    before = dbo.execute("SELECT stock FROM dbo.Ingredient WHERE ingredient_id='I001'").fetchval()
    reason = "阶段三-" + secrets.token_hex(6)
    response = client.post(
        "/api/admin/stock",
        json={
            "ingredient_id": "I001", "operation": "调整", "amount": "1.00",
            "employee_id": "E001", "reason": reason,
        },
        headers={"X-CSRF-Token": token(client)},
    )
    assert response.status_code == 200, response.get_data(as_text=True)
    assert Decimal(response.get_json()["stock"]) == before + 1
    assert dbo.execute(
        "SELECT COUNT(*) FROM dbo.StockAudit WHERE ingredient_id='I001' "
        "AND operation=N'调整' AND employee_id='E001' AND reason=?", reason).fetchval() == 1
    dbo.execute("UPDATE dbo.Ingredient SET stock=? WHERE ingredient_id='I001'", before)


def test_sales_stats_date_filter(client, login):
    login("manager1")
    response = client.get("/api/admin/stats?start_date=2026-10-04&end_date=2026-10-04")
    assert response.status_code == 200, response.get_data(as_text=True)
    data = response.get_json()
    assert set(data) == {"overview", "products", "daily", "start_date", "end_date"}
    assert len(data["daily"]) == 1
    assert data["daily"][0]["sale_date"] == "2026-10-04"
    assert client.get("/admin/stats?start_date=bad&end_date=2026-10-04").status_code == 400



def test_category_discount_and_order_reduction_are_saved(client, login, dbo):
    original_price = dbo.execute("SELECT base_price FROM dbo.Product WHERE product_id='P001'").fetchval()
    shared_category = dbo.execute("SELECT COL_LENGTH('dbo.ProductCategory','discount_rate')").fetchval() is not None
    original_category = None
    if shared_category:
        original_category = dbo.execute("SELECT category_id FROM dbo.Product WHERE product_id='P001'").fetchval()
    try:
        dbo.execute("UPDATE dbo.Product SET base_price=43.75 WHERE product_id='P001'")
        if shared_category:
            dbo.execute("INSERT dbo.ProductCategory(category_id,category_name,discount_rate) "
                        "VALUES ('A3PYDISC',N'测试优惠分类',0.80)")
            dbo.execute("UPDATE dbo.Product SET category_id='A3PYDISC' WHERE product_id='P001'")
        else:
            dbo.execute("INSERT dbo.ProductDiscountCategory(product_id,category_id) VALUES('P001','TEST')")
        login("guesta")
        response = client.post(
            "/api/orders",
            json={
                "items": [
                    {"product_id": "P001", "quantity": 1, "specs": ["S007", "S004", "S001"], "addons": []}
                    for _ in range(3)
                ],
                "payment_succeeded": True,
            },
            headers={"X-CSRF-Token": token(client)},
        )
        assert response.status_code == 201, response.get_data(as_text=True)
        order_id = response.get_json()["order_id"]
        order_row = dbo.execute(
            "SELECT total_amount,total_discount,order_reduction FROM dbo.SalesOrder WHERE order_id=?",
            order_id,
        ).fetchone()
        assert tuple(order_row) == (Decimal("100.00"), Decimal("31.25"), Decimal("5.00"))
        items = dbo.execute(
            "SELECT product_discount,reduction_share,paid_amount FROM dbo.OrderItem WHERE order_id=? ORDER BY item_id",
            order_id,
        ).fetchall()
        assert [row.product_discount for row in items] == [Decimal("8.75")] * 3
        assert sum(row.reduction_share for row in items) == Decimal("5.00")
        assert sum(row.paid_amount for row in items) == Decimal("100.00")
        for path, account in ((f"/my/orders/{order_id}", "guesta"), (f"/admin/orders/{order_id}", "manager1")):
            login(account)
            receipt = client.get(path)
            assert receipt.status_code == 200
            html = receipt.get_data(as_text=True)
            for explanation in ("分类八折", "折后 ￥105.00", "本单减 ￥5.00", "满减分摊", "−￥1.67",
                                "−￥1.66", "实付 ￥100.00", "共省 ￥31.25"):
                assert explanation in html
    finally:
        if shared_category:
            dbo.execute("UPDATE dbo.Product SET category_id=? WHERE product_id='P001'", original_category)
            dbo.execute("DELETE dbo.ProductCategory WHERE category_id='A3PYDISC'")
        else:
            dbo.execute("DELETE dbo.ProductDiscountCategory WHERE product_id='P001'")
        dbo.execute("UPDATE dbo.Product SET base_price=? WHERE product_id='P001'", original_price)


@pytest.mark.parametrize("ingredient,delta,reason,employee,status", [
    ("I001", 0, "报损", "E002", 400),
    ("I001", 1, "", "E002", 400),
    ("I001", 1, "盘盈", "MISSING", 409),
    ("MISSING", 1, "盘盈", "E002", 404),
])
def test_invalid_adjustment_preserves_stock_and_audit(client, login, dbo, ingredient, delta, reason, employee, status):
    login("clerk1")
    stock = dbo.execute("SELECT SUM(stock) FROM dbo.Ingredient").fetchval()
    count = dbo.execute("SELECT COUNT(*) FROM dbo.StockAudit").fetchval()
    response = client.post("/api/admin/stock", json={"operation": "调整", "ingredient_id": ingredient,
        "amount": delta, "reason": reason, "employee_id": employee}, headers={"X-CSRF-Token": token(client)})
    assert response.status_code == status
    assert dbo.execute("SELECT SUM(stock) FROM dbo.Ingredient").fetchval() == stock
    assert dbo.execute("SELECT COUNT(*) FROM dbo.StockAudit").fetchval() == count


def test_report_zero_range_and_reversed_dates(client, login):
    login("manager1")
    empty = client.get("/api/admin/stats?start_date=1900-01-01&end_date=1900-01-03").get_json()
    assert empty["overview"]["order_count"] == 0 and empty["overview"]["average_order_amount"] == "0.00"
    assert empty["products"] == [] and len(empty["daily"]) == 3
    assert all(row["total_sales"] == "0.00" for row in empty["daily"])
    assert client.get("/api/admin/stats?start_date=2000-01-02&end_date=2000-01-01").status_code == 400
