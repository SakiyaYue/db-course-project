"""店长统计与库存服务。"""

from __future__ import annotations

import re
from datetime import date
from decimal import Decimal, InvalidOperation

from ..security import service_roles

from ..dao import admin_dao
from ..errors import AppError, translate_db_error

ID_PATTERN = re.compile(r"^[A-Za-z0-9_-]{1,10}$")
OPERATIONS = ("补库", "盘点", "调整")


@service_roles("manager")
def stats(conn, start=None, end=None) -> dict:
    if start is not None or end is not None:
        if not all(isinstance(v, str) and re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", v) for v in (start, end)):
            raise AppError("invalid_dates", "请提供起止日期，格式为 YYYY-MM-DD。", 400)
        try:
            start, end = date.fromisoformat(start), date.fromisoformat(end)
        except ValueError as exc:
            raise AppError("invalid_dates", "销售日期无效。", 400) from exc
    try:
        return admin_dao.sales_stats(conn, start, end)
    except Exception as exc:
        raise translate_db_error(exc) from exc


def _quantity(raw):
    try:
        value = Decimal(str(raw))
    except InvalidOperation as exc:
        raise AppError("invalid_amount", "数量必须是数字。", 400) from exc
    if not value.is_finite() or value.as_tuple().exponent < -2 or abs(value) > Decimal("99999999.99"):
        raise AppError("invalid_amount", "数量超出范围或超过两位小数。", 400)
    return value


@service_roles("clerk", "manager")
def ingredients(conn, target=None, safety="0") -> list[dict]:
    target = None if target in (None, "") else _quantity(target)
    safety = _quantity(safety)
    if safety < 0 or (target is not None and target < 0):
        raise AppError("invalid_amount", "库存目标和安全库存须非负。", 400)
    try:
        return admin_dao.list_ingredients(conn, target, safety)
    except Exception as exc:
        raise translate_db_error(exc) from exc


@service_roles("manager")
def restock_history(conn, params):
    filters = {}
    for key in ("date_from", "date_to"):
        raw = params.get(key, "")
        if raw:
            try:
                value = date.fromisoformat(raw)
                if value.isoformat() != raw:
                    raise ValueError()
            except ValueError as exc:
                raise AppError("invalid_date", "请填写有效的日期。", 400) from exc
            filters[key] = value
    if filters.get("date_from", date.min) > filters.get("date_to", date.max):
        raise AppError("invalid_date_range", "开始日期不能晚于结束日期。", 400)
    page = params.get("page", "1")
    if not re.fullmatch(r"[1-9][0-9]{0,6}", page):
        raise AppError("invalid_page", "页码无效。", 400)
    page = int(page)
    page_size = 30
    try:
        rows = admin_dao.list_restocks(conn, filters, page, page_size)
    except Exception as exc:
        raise translate_db_error(exc) from exc
    return {"rows": rows[:page_size], "has_more": len(rows) > page_size,
            "page": page, "filters": filters}


@service_roles("manager")
def employees(conn) -> list[dict]:
    try:
        return admin_dao.list_employees(conn)
    except Exception as exc:
        raise translate_db_error(exc) from exc


@service_roles("clerk", "manager")
def adjust_stock(conn, ingredient_id: str | None, operation: str | None, amount, employee_id=None, reason=None) -> dict:
    ingredient_id = (ingredient_id or "").strip()
    if not ID_PATTERN.fullmatch(ingredient_id):
        raise AppError("invalid_id", "原料编号格式不正确。", 400)
    if operation not in OPERATIONS:
        raise AppError("invalid_operation", "请选择调整、补库或盘点。", 400)
    value = _quantity(amount)
    if (operation == "调整" and value == 0) or (operation == "补库" and value <= 0) or (operation == "盘点" and value < 0):
        raise AppError("invalid_amount", "调整量须非零，补库量须为正，实盘数须非负。", 400)
    if operation == "调整" or employee_id is not None or reason is not None:
        if not isinstance(employee_id, str) or not ID_PATTERN.fullmatch(employee_id):
            raise AppError("invalid_employee", "请填写有效的经手员工编号。", 400)
        if not isinstance(reason, str) or not 1 <= len(reason.strip()) <= 200:
            raise AppError("invalid_reason", "请填写 1 至 200 字的调整原因。", 400)
    try:
        return admin_dao.adjust_stock(conn, ingredient_id, operation, value, employee_id, reason)
    except Exception as exc:
        raise translate_db_error(exc) from exc
