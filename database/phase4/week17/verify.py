"""在新建的第四阶段专用实验库验收。会模拟盘点并实际提交入库。"""
import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from decimal import Decimal
import json
from pathlib import Path
import sys
from threading import Barrier

import pyodbc

from restock import BUSINESS_DAY, confirm, connect, preview, rows, trace

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "week16"))
from train_predict import connect as connect_prediction, run as predict

DAY = BUSINESS_DAY
MILK = "I004"


def check(ok, message):
    if not ok:
        raise AssertionError(message)


def expected_error(action, number):
    try:
        action()
    except pyodbc.Error as exc:
        if f"({number})" in str(exc):
            return number
        raise
    raise AssertionError(f"预期错误 {number} 未出现")


def snapshot(db):
    return rows(db.execute("""
        SELECT i.ingredient_id,i.stock,
          (SELECT COUNT(*) FROM dbo.StockAudit WHERE ingredient_id=i.ingredient_id) AS audits,
          (SELECT COUNT(*) FROM dbo.RestockItem WHERE ingredient_id=i.ingredient_id) AS items,
          (SELECT COUNT(*) FROM dbo.RestockOrder) AS orders,
          (SELECT COUNT(*) FROM dbo.ForecastReceipt) AS receipts,
          (SELECT COUNT(*) FROM dbo.ForecastFeedback) AS feedback
        FROM dbo.Ingredient i ORDER BY i.ingredient_id
    """))


def count_milk(db, value):
    # 只在验收脚本中模拟一次盘点。触发器记录前后值。
    db.execute("UPDATE dbo.Ingredient SET stock=? WHERE ingredient_id=?", value, MILK)
    check(snapshot(db)[3]["stock"] == value, "模拟盘点失败")


def forecast():
    with closing(connect_prediction()) as db:
        return predict(db)[0]


def selection(db, run_id):
    db.execute("BEGIN TRANSACTION")
    try:
        # 仅在本事务里放入较新的失败、未完成、过期和缺失明细的记录。
        db.execute("""
            INSERT dbo.prediction_run(prediction_date,train_start_date,train_end_date,dataset_version,
                model_name,model_version,status,finished_at)
            SELECT DATEADD(day,x.offset_days,prediction_date),train_start_date,
                   DATEADD(day,x.offset_days,train_end_date),
                   dataset_version,model_name,model_version,x.status,SYSDATETIME()
            FROM dbo.prediction_run p CROSS JOIN (VALUES
                (0,'FAILED'),(0,'RUNNING'),(-1,'SUCCESS'),(0,'SUCCESS')
            ) x(offset_days,status) WHERE p.run_id=?
        """, run_id)
        check(preview(db, DAY)[0]["run_id"] == run_id, "选择了无效批次")
        expected_error(lambda: preview(db, DAY.replace(day=28)), 53201)
    finally:
        db.execute("ROLLBACK")


def failure_after_stock(db, run_id):
    # 仅本连接触发，发生在入库写完库存后、反馈写入前。
    db.execute("""
        CREATE TRIGGER dbo.trg_week17_test ON dbo.ForecastReceipt AFTER INSERT AS
        IF TRY_CONVERT(int,SESSION_CONTEXT(N'week17_test'))=1
            THROW 53230,N'测试：库存更新后中断',1;
    """)
    try:
        db.execute("EXEC sys.sp_set_session_context N'week17_test',1")
        expected_error(lambda: confirm(db, DAY, run_id), 53230)
    finally:
        db.execute("EXEC sys.sp_set_session_context N'week17_test',NULL")
        db.execute("DROP TRIGGER dbo.trg_week17_test")


def simultaneous(run_id):
    barrier = Barrier(2, timeout=15)

    def attempt():
        with closing(connect()) as db:
            db.execute("EXECUTE AS USER='week17_manager'")
            barrier.wait()
            try:
                confirm(db, DAY, run_id)
                return "已入库"
            except pyodbc.Error as exc:
                if "(53205)" in str(exc):
                    return "重复拒绝"
                raise

    with ThreadPoolExecutor(max_workers=2) as pool:
        result = list(pool.map(lambda _: attempt(), range(2)))
    check(sorted(result) == sorted(["已入库", "重复拒绝"]), "并发入库异常")
    return result


def verify(db, repeat=False):
    report = {}
    before = snapshot(db)
    if repeat:
        # 再次验收用新预测，保留之前的补货单和流水。
        count_milk(db, 32050)
        forecast()
        before = snapshot(db)
    check(before[3]["stock"] == 32050 and (repeat or not before[0]["receipts"]),
          "请使用初始实验库，重复实验请显式指定 --repeat")
    first = preview(db, DAY)[0]["run_id"]
    db.execute("EXECUTE AS USER='week17_manager'")
    try:
        zero = confirm(db, DAY, first)
    finally:
        db.execute("REVERT")
    after = snapshot(db)
    check(all(a["stock"] == b["stock"] and a["audits"] == b["audits"] and a["orders"] == b["orders"]
              for a, b in zip(before, after, strict=True)), "零需求改变了库存")
    check(len(zero) == 9 and all(row["status"] == "无需补货" and row["stock_before"] == row["stock_after"]
                                 for row in zero), "零需求")
    report["zero"] = zero
    count_milk(db, 10000)
    current = forecast()
    selection(db, current)
    report["selection"] = "跳过失败、运行中、日期不符和缺失明细的记录，无匹配日期停止"
    advice = preview(db, DAY)
    check(advice[3]["suggested_qty"] == Decimal("12357.56"), "牛奶建议量与存档不符")
    report["preview"] = advice
    expected_error(lambda: confirm(db, DAY, first), 53204)
    count_milk(db, 10001)
    stale = snapshot(db)
    expected_error(lambda: confirm(db, DAY, current), 53206)
    check(stale == snapshot(db), "过期库存仍写入")
    count_milk(db, 10000)
    before = snapshot(db)
    for changes in [[(MILK, Decimal("-1"), "负数")], [(MILK, Decimal(1), "")],
                    [("I999", Decimal(1), "不存在")]]:
        expected_error(lambda: confirm(db, DAY, current, changes), 53208)
    db.execute("""
        IF DATABASE_PRINCIPAL_ID(N'week17_clerk') IS NULL
            CREATE USER week17_clerk WITHOUT LOGIN;
        EXECUTE AS USER='week17_clerk';
    """)
    try:
        expected_error(lambda: confirm(db, DAY, current), 229)
    finally:
        db.execute("REVERT")
    failure_after_stock(db, current)
    check(before == snapshot(db), "失败后留下补货单、库存或流水")
    report["rollback"] = {"before": before, "after": snapshot(db)}
    report["concurrent"] = simultaneous(current)
    expected_error(lambda: confirm(db, DAY, current), 53205)
    result = trace(db, current)
    milk = result["feedback"][3]
    check(milk["stock_after"] == Decimal("22357.56") and milk["actual_qty"] == Decimal("12357.56"),
          "实际入库量错误")
    check(len(result["products"]) == 36 and len(result["feedback"]) == 9, "关联明细不足")
    result["audit"] = rows(db.execute("""
        SELECT reference_id,ingredient_id,stock_before,stock_delta,stock_after,operation,changed_at
        FROM dbo.StockAudit WHERE reference_id=? ORDER BY audit_id
    """, milk["restock_id"]))
    result["order"] = rows(db.execute("""
        SELECT o.restock_id,o.status,o.received_at,i.ingredient_id,i.quantity
        FROM dbo.RestockOrder o JOIN dbo.RestockItem i ON i.restock_id=o.restock_id
        WHERE o.restock_id=?
    """, milk["restock_id"]))
    check(len(result["audit"]) == len(result["order"]) == 1
          and result["audit"][0]["stock_delta"] == result["order"][0]["quantity"] == milk["actual_qty"],
          "入库单或流水不一致")
    report["receipt"] = result
    count_milk(db, 10000)
    adjusted = forecast()
    diff = confirm(db, DAY, adjusted, [(MILK, Decimal(12000), "供应商按整箱配送")])[3]
    check(diff["stock_after"] == 22000 and diff["reason"], "差异反馈异常")
    report["adjusted"] = diff
    report["access_denied"] = 229
    report["final_stock"] = snapshot(db)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--repeat", action="store_true", help="模拟恢复初始库存，使用新批次再做一次验收")
    args = parser.parse_args()
    if args.out.exists():
        parser.error("请指定新的输出文件")
    args.out.parent.mkdir(parents=True, exist_ok=True)
    # 注入故障后，驱动可能保留已终止的会话。验收使用独立连接。
    pyodbc.pooling = False
    with closing(connect()) as db:
        data = verify(db, args.repeat)
    with args.out.open("x", encoding="utf-8") as out:
        json.dump(data, out, ensure_ascii=False, indent=2, default=str)
    print("验收通过", args.out)


if __name__ == "__main__":
    main()
