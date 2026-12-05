"""Install A's SQL objects atomically on an initialized v1.0 working copy."""
import argparse
import json
from pathlib import Path

import pyodbc

from prepare_test_database import ALLOWED_TARGETS, ROOT, connection_string, execute


def install(conn, legacy_states=None):
    scripts = ROOT / "database/migrations/phase3-a"
    log = []
    valid_states = {"待扣减", "已扣减", "已返库", "无需扣减"}
    if legacy_states is not None and not isinstance(legacy_states, dict):
        raise ValueError("历史订单映射必须是 JSON 对象")
    for order_id, state in (legacy_states or {}).items():
        if not isinstance(order_id, str) or not 1 <= len(order_id.strip()) <= 10:
            raise ValueError("历史订单编号格式无效")
        if not isinstance(state, str) or state not in valid_states:
            raise ValueError(f"历史订单 {order_id} 的库存状态无效")
    cursor = conn.cursor()
    try:
        target = cursor.execute("SELECT DB_NAME()").fetchval()
        if target not in ALLOWED_TARGETS:
            raise ValueError(f"不支持的目标库 {target}")
        cursor.execute("SET XACT_ABORT ON; SET ARITHABORT ON; BEGIN TRANSACTION")
        cursor.execute("""
            DECLARE @rc int;
            EXEC @rc=sys.sp_getapplock @Resource=N'phase3-a-install',
                @LockMode='Exclusive',@LockOwner='Transaction',@LockTimeout=10000;
            IF @rc<0 THROW 52900,N'无法取得迁移锁。',1;
        """)
        if cursor.execute("""
            SELECT COUNT(*) FROM sys.extended_properties
            WHERE class=0 AND name=N'TeabarDB.Phase3AB.Installed'
        """).fetchval():
            raise ValueError("A/B 已联装，请使用 install_phase3_ab.py，避免覆盖共享视图")
        if cursor.execute("""
            SELECT COUNT(*) FROM sys.extended_properties WHERE class=0 AND name=N'TeabarDB.SchemaVersion'
            AND CONVERT(nvarchar(20),value)=N'1.0'
        """).fetchval() != 1:
            raise ValueError("请先安装 v1.0 和 Web 扩展")
        if cursor.execute("SELECT COL_LENGTH('dbo.SalesOrder','stock_state')").fetchval() is None:
            cursor.execute("""CREATE TABLE #LegacyStock (
                order_id varchar(10) COLLATE DATABASE_DEFAULT PRIMARY KEY, stock_state nvarchar(12) NOT NULL)""")
            if legacy_states:
                for oid, state in legacy_states.items():
                    if cursor.execute("SELECT 1 FROM dbo.SalesOrder WHERE order_id=?", oid).fetchone() is None:
                        raise ValueError(f"历史订单 {oid} 不存在")
                    cursor.execute("INSERT #LegacyStock VALUES (?,?)", oid, state)
            execute(conn, (scripts / "schema.sql").read_text(encoding="utf-8-sig"), "schema.sql", log)
        for name in ("function.sql", "procedure.sql", "order_transaction.sql", "restock_history.sql"):
            execute(conn, (scripts / name).read_text(encoding="utf-8-sig"), name, log)
        cursor.execute("COMMIT")
    except Exception:
        cursor.execute("IF XACT_STATE()<>0 ROLLBACK")
        raise
    finally:
        cursor.close()
    return log


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--database", required=True, choices=ALLOWED_TARGETS)
    parser.add_argument("--server", default="localhost")
    parser.add_argument("--driver", default="ODBC Driver 18 for SQL Server")
    parser.add_argument("--legacy-states", type=Path, help="经核对的旧单库存状态 JSON 对象")
    args = parser.parse_args()
    conn = pyodbc.connect(connection_string(args.server, args.database, args.driver), autocommit=True)
    try:
        states = json.loads(args.legacy_states.read_text(encoding="utf-8-sig")) if args.legacy_states else {}
        print("\n".join(install(conn, states)))
    finally:
        conn.close()
