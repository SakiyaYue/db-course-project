"""Install B's objects and the A/B bridge on the isolated, A-migrated test database."""
import argparse
import json
from pathlib import Path

import pyodbc

from prepare_test_database import AB_TEST_TARGET, ROOT, connection_string, execute


def install(conn):
    scripts = ROOT / "database/phase3/role-b"
    log = []
    cursor = conn.cursor()
    started = False
    try:
        target, depth, implicit = cursor.execute("SELECT DB_NAME(), @@TRANCOUNT, @@OPTIONS & 2").fetchone()
        if target != AB_TEST_TARGET or depth != 0 or implicit or not conn.autocommit:
            raise ValueError("请使用独立 A/B 测试库、ODBC 自动提交连接，且关闭隐式事务")
        a_ready, fixture = cursor.execute("""
            SELECT COL_LENGTH(N'dbo.OrderItem', N'paid_amount'),
                   (SELECT COUNT(*) FROM sys.extended_properties
                    WHERE class = 0 AND name = N'TeabarDB.Phase3B.TestStockState')
        """).fetchone()
        if a_ready is None or fixture:
            raise ValueError("请先安装 A 的正式迁移")
        cursor.execute("SET XACT_ABORT ON; SET ARITHABORT ON; BEGIN TRANSACTION")
        started = True
        cursor.execute("""
            DECLARE @rc int;
            EXEC @rc = sys.sp_getapplock @Resource=N'phase3-a-install',
                @LockMode='Exclusive', @LockOwner='Transaction', @LockTimeout=10000;
            IF @rc < 0 THROW 52950, N'无法取得 A/B 安装锁。', 1;
        """)
        order_sql = ROOT / "database/migrations/phase3-a/order_transaction.sql"
        execute(conn, order_sql.read_text(encoding="utf-8-sig"), order_sql.name, log)
        for name in ("schema.sql", "trigger.sql", "restock_transaction.sql",
                     "window_query.sql", "recursive_query.sql", "ab_compatibility.sql"):
            execute(conn, (scripts / name).read_text(encoding="utf-8-sig"), name, log)
        cursor.execute("COMMIT TRANSACTION")
    except Exception:
        if started:
            cursor.execute("IF XACT_STATE() <> 0 ROLLBACK TRANSACTION")
        raise
    finally:
        cursor.close()
    return log


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--server", default="localhost")
    parser.add_argument("--driver", default="ODBC Driver 18 for SQL Server")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    conn = pyodbc.connect(connection_string(args.server, AB_TEST_TARGET, args.driver), autocommit=True)
    try:
        log = install(conn)
    finally:
        conn.close()
    report = "\n".join(log + [json.dumps({"result": "AB_INSTALLED", "database": AB_TEST_TARGET})])
    if args.output:
        args.output.write_text(report + "\n", encoding="utf-8")
    else:
        print(report)


if __name__ == "__main__":
    main()
