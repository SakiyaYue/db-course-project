"""店长统计、库存与员工 DAO。"""

from __future__ import annotations

import datetime as _dt
from decimal import Decimal

import pyodbc

from .common import cursor_scope, first_result as _rows, query


def sales_stats(conn, start, end):
    if start is None and end is None:
        bounds = query(conn, "SELECT COALESCE(MIN(CONVERT(date,order_time)),CONVERT(date,GETDATE())) AS first_day,"
                       " COALESCE(MAX(CONVERT(date,order_time)),CONVERT(date,GETDATE())) AS last_day"
                       " FROM dbo.SalesOrder WHERE status=N'已完成'")[0]
        start, end = bounds["first_day"], bounds["last_day"]
    with cursor_scope(conn) as cursor:
        cursor.execute("EXEC teabar_api.usp_SalesStats ?,?", start, end)
        sets = []
        while True:
            if cursor.description:
                names = [column[0] for column in cursor.description]
                sets.append([dict(zip(names, row)) for row in cursor.fetchall()])
            if not cursor.nextset():
                break
    overview, products, daily = sets
    for rows in sets:
        for row in rows:
            for key, value in row.items():
                if isinstance(value, Decimal):
                    row[key] = format(value, ".2f")
                elif isinstance(value, _dt.date):
                    row[key] = value.isoformat()
    for row in products:
        row.update(cups_sold=row["total_quantity"], sales_amount=row["total_sales"])
    for row in daily:
        row["sales_amount"] = row["total_sales"]
    return {"overview": overview[0], "products": products, "daily": daily,
            "start_date": start.isoformat(), "end_date": end.isoformat()}


def list_ingredients(conn, target, safety):
    rows = query(conn, "SELECT ingredient_id,ingredient_name,unit,stock,status,"
                 " CASE WHEN CAST(? AS decimal(10,2)) IS NULL THEN "
                 "teabar_api.fn_ForecastReorderQty(ingredient_id,CONVERT(date,GETDATE()),?) "
                 "ELSE teabar_api.fn_ReorderQty(ingredient_id,?) END AS reorder_qty "
                 "FROM teabar_api.vw_Stock ORDER BY ingredient_id", target, safety, target)
    for row in rows:
        for field in ("stock", "reorder_qty"):
            row[field] = format(row[field], ".2f")
    return rows


def list_restocks(conn, filters, page, page_size):
    conditions = []
    values = []
    for key, condition in (("date_from", "changed_at >= ?"),
                           ("date_to", "CONVERT(date, changed_at) <= ?")):
        if filters.get(key):
            conditions.append(condition)
            values.append(filters[key])
    where = " WHERE " + " AND ".join(conditions) if conditions else ""
    return query(conn,
                 "SELECT changed_at, ingredient_id, ingredient_name, unit, stock_before, stock_delta,"
                 " stock_after, employee_id, employee_name, actor_login, reason, operation"
                 " FROM teabar_api.vw_RestockHistory" + where +
                 " ORDER BY changed_at DESC, audit_id DESC OFFSET ? ROWS FETCH NEXT ? ROWS ONLY",
                 *values, (page - 1) * page_size, page_size + 1)


def list_employees(conn: pyodbc.Connection) -> list[dict]:
    cursor = conn.cursor()
    try:
        cursor.execute(
            "SELECT employee_id, name, role, status, salary FROM dbo.Employee ORDER BY employee_id"
        )
        rows = _rows(cursor)
    finally:
        cursor.close()
    for row in rows:
        salary = row.get("salary")
        row["salary"] = f"{salary:.2f}" if isinstance(salary, Decimal) else salary
    return rows


def adjust_stock(conn: pyodbc.Connection, ingredient_id: str, operation: str, amount: Decimal, employee_id, reason) -> dict:
    cursor = conn.cursor()
    try:
        if operation == "调整":
            cursor.execute("EXEC teabar_api.usp_AdjustIngredientStock ?,?,?,?", ingredient_id, amount, reason, employee_id)
        else:
            cursor.execute("EXEC teabar_api.usp_AdjustStock ?,?,?,?,?", ingredient_id, operation, amount, employee_id, reason)
        rows = _rows(cursor)
    finally:
        cursor.close()
    if not rows:
        raise pyodbc.Error("no_result", "(52109) 库存调整未返回结果。")
    row = rows[0]
    return {
        "ingredient_id": row["ingredient_id"],
        "stock": f"{row['stock']:.2f}",
        "unit": row["unit"],
        "stock_delta": format(row["stock_delta"], ".2f"),
    }
