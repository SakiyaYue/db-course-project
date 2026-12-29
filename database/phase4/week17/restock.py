"""第 17 周独立实验库的安装、预览、确认与追溯。"""
import argparse
from contextlib import closing
from datetime import date
from decimal import Decimal, InvalidOperation
import json
from pathlib import Path
import re

import pyodbc

HERE = Path(__file__).resolve().parent
DATABASE = "TeabarDB_Phase4_Test"
BUSINESS_DAY = date(2026, 12, 27)


def connect():
    db = pyodbc.connect(
        "DRIVER={ODBC Driver 18 for SQL Server};SERVER=localhost;"
        f"DATABASE={DATABASE};Trusted_Connection=yes;TrustServerCertificate=yes;",
        autocommit=True, timeout=8
    )
    if db.execute("SELECT DB_NAME()").fetchval() != DATABASE:
        db.close()
        raise RuntimeError("目标库不匹配")
    db.timeout = 30
    return db


def install(db):
    cur = db.cursor()
    cur.execute("SET XACT_ABORT ON; SET ARITHABORT ON; BEGIN TRANSACTION")
    try:
        cur.execute("""
            IF OBJECT_ID(N'dbo.DailyStock',N'U') IS NULL
                THROW 53200,N'请先生成第15周历史数据',1;
            IF DATABASE_PRINCIPAL_ID(N'teabar_manager') IS NULL
                CREATE ROLE teabar_manager;
            IF DATABASE_PRINCIPAL_ID(N'week17_manager') IS NULL
                CREATE USER week17_manager WITHOUT LOGIN;
            IF IS_ROLEMEMBER(N'teabar_manager',N'week17_manager')=0
                ALTER ROLE teabar_manager ADD MEMBER week17_manager;
        """)
        phase3 = HERE.parents[1] / "phase3/role-b"
        scripts = [HERE.parent / "week16/schema.sql", phase3 / "schema.sql",
                   phase3 / "trigger.sql", phase3 / "restock_transaction.sql",
                   HERE / "restock_transaction.sql"]
        for path in scripts:
            for batch in re.split(r"(?im)^\s*GO\s*$", path.read_text(encoding="utf-8-sig")):
                if batch.strip():
                    cur.execute(batch)
                    while cur.nextset():
                        pass
        cur.execute("COMMIT")
    except Exception:
        cur.execute("IF XACT_STATE()<>0 ROLLBACK")
        raise


def rows(cursor):
    names = [col[0] for col in cursor.description]
    return [dict(zip(names, row)) for row in cursor]


def preview(db, day):
    return rows(db.execute("EXEC teabar_api.usp_PreviewForecast ?", day))


def confirm(db, day, run, changes=()):
    sql = "SET NOCOUNT ON; DECLARE @changes teabar_api.ArrivalChanges;\n"
    params = []
    for ingredient, qty, reason in changes:
        if not re.fullmatch(r"[A-Za-z0-9_-]{1,10}", ingredient):
            raise ValueError("原料编号无效")
        if not qty.is_finite() or qty.as_tuple().exponent < -2 or abs(qty) > 99999999.99:
            raise ValueError("数量须在库存范围内，最多两位小数")
        if len(reason) > 200:
            raise ValueError("原因过长")
        sql += "INSERT @changes VALUES (?, ?, ?);\n"
        params.extend([ingredient, qty, reason])
    cur = db.execute(sql + "EXEC teabar_api.usp_ReceiveForecast ?, ?, @changes", *params, day, run)
    while cur.nextset():
        pass
    return feedback(db, run)


def feedback(db, run):
    return rows(db.execute(
        "SELECT * FROM teabar_api.vw_ForecastFeedback WHERE run_id=? ORDER BY ingredient_id", run))


def trace(db, run):
    return {
        "products": rows(db.execute(
            "SELECT * FROM teabar_api.vw_ForecastProducts WHERE run_id=? ORDER BY product_id,ingredient_id", run)),
        "feedback": feedback(db, run),
        "failures": rows(db.execute(
            "SELECT * FROM dbo.ForecastFailure WHERE requested_run=? ORDER BY attempt_id", run)),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action", required=True)
    sub.add_parser("install")
    for action in ("preview", "confirm"):
        cmd = sub.add_parser(action)
        cmd.add_argument("--day", type=date.fromisoformat, default=BUSINESS_DAY)
        if action == "confirm":
            cmd.add_argument("--run", type=int, required=True)
            cmd.add_argument("--change", nargs=3, action="append", default=[],
                             metavar=("原料编号", "实际量", "原因"))
    sub.add_parser("trace").add_argument("--run", type=int, required=True)
    args = parser.parse_args()
    with closing(connect()) as db:
        if args.action == "install":
            install(db)
            print("补货对象安装完成")
            return
        if args.action == "preview":
            result = preview(db, args.day)
        elif args.action == "confirm":
            changes = [(key, Decimal(value), reason) for key, value, reason in args.change]
            result = confirm(db, args.day, args.run, changes)
        else:
            result = trace(db, args.run)
        print(json.dumps(result, ensure_ascii=False, default=str, indent=2))


if __name__ == "__main__":
    try:
        main()
    except (pyodbc.Error, InvalidOperation, ValueError) as exc:
        raise SystemExit(str(exc)) from exc
