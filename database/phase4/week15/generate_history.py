"""单店历史模拟。默认只预览，--create 才在本机新建独立实验库。"""
import argparse
import csv
import json
import re
from collections import Counter
from contextlib import closing
from datetime import date, datetime, time, timedelta
from pathlib import Path
from random import Random
from uuid import UUID

import pyodbc


HERE = Path(__file__).resolve().parent
DB_DIR = HERE.parents[1]
TARGET = "TeabarDB_Phase4_Test"
OUTPUT = DB_DIR.parent / "local-results/week15/history"
START = date(2026, 9, 28)
DAYS = 90
SEED = 20261226
BASE = 120
# 本批次覆盖的假期和调休，参照 github.com/NateScarlet/holiday-cn/blob/master/2026.json
HOLIDAYS = {date(2026, 10, d) for d in range(1, 8)}
MAKEUP = {date(2026, 10, 10)}
PAUSES = {
    date(2026, 11, 12): ("P004", "茉莉绿茶单品临时停售"),
    date(2026, 12, 16): ("P001", "柠檬压榨设备检修"),
}
MONTH_FACTOR = {9: 1.05, 10: 1.00, 11: 0.95, 12: 0.90}
# 热度与 9、10、11、12 月商品系数。先相乘，再在当日可售商品间按权重抽样。
POPULARITY = {
    "P001": (30, (1.30, 1.10, 0.85, 0.65)),
    "P002": (35, (0.85, 1.00, 1.15, 1.30)),
    "P003": (20, (0.95, 1.00, 1.05, 1.10)),
    "P004": (15, (1.15, 1.05, 0.90, 0.80)),
}
# 10:00 到 21:59。工作日傍晚高峰，休息日下午高峰。
WORK_HOURS = (2, 4, 10, 8, 7, 7, 8, 12, 16, 13, 9, 4)
REST_HOURS = (3, 5, 9, 12, 14, 14, 12, 9, 8, 7, 5, 2)


def day_type(day):
    if day in HOLIDAYS:
        return "国庆假期", 1.60
    if day in MAKEUP:
        return "调休上班", 1.00
    return {4: ("周五", 1.15), 5: ("周六", 1.40), 6: ("周日", 1.30)}.get(
        day.weekday(), ("普通工作日", 1.00)
    )


def simulate():
    daily = Random(SEED)
    rng = Random(f"orders-{SEED}")
    calendar, orders, items = [], [], []
    for offset in range(DAYS):
        day = START + timedelta(days=offset)
        label, factor = day_type(day)
        noise = round(daily.uniform(0.85, 1.15), 5)
        count = round(BASE * factor * MONTH_FACTOR[day.month] * noise)
        weekend = day.weekday() >= 5
        work = day in MAKEUP or (not weekend and day not in HOLIDAYS)
        paused, reason = PAUSES.get(day, (None, None))
        calendar.append((day.isoformat(), day.isoweekday(), int(weekend), int(day in HOLIDAYS),
                         int(work), label, factor, MONTH_FACTOR[day.month], noise, count, paused, reason))
        pids = [p for p in POPULARITY if p != paused]
        weights = [POPULARITY[p][0] * POPULARITY[p][1][day.month - 9] for p in pids]
        hours = rng.choices(range(10, 22), weights=WORK_HOURS if work else REST_HOURS, k=count)
        stamps = sorted(datetime.combine(day, time(h, rng.randrange(60), rng.randrange(60))) for h in hours)
        for stamp in stamps:
            oid = f"W{len(orders)+1:09d}"
            member = rng.choice(("M001", "M002", "M003", "M004")) if rng.random() < 0.45 else None
            guest = None if member else str(UUID(int=rng.getrandbits(128), version=4))
            status = "已取消" if rng.random() < 0.03 else "已完成"
            orders.append((oid, stamp.isoformat(), member, guest, status))
            qty = rng.choices((1, 2, 3, 4), (70, 20, 8, 2))[0]
            # 只合并商品、规格与加料完全相同的杯子。
            basket = Counter()
            for pid in rng.choices(pids, weights=weights, k=qty):
                sugar = rng.choices(("S001", "S002", "S003"), (45, 40, 15))[0]
                ice = rng.choices(("S004", "S005", "S006"), (45, 35, 20))[0]
                cup = rng.choices(("S007", "S008", "S009"), (55, 35, 10))[0]
                extra = rng.choices((None, "A001", "A002", "A003"), (75, 10, 8, 7))[0]
                basket[pid, sugar, ice, cup, extra] += 1
            for options, n in basket.items():
                items.append((f"L{len(items)+1:09d}", oid, *options, n))
    return calendar, orders, items


def connect(db):
    return pyodbc.connect("DRIVER={ODBC Driver 18 for SQL Server};SERVER=localhost;"
                          f"DATABASE={db};Trusted_Connection=yes;TrustServerCertificate=yes;",
                          autocommit=True, timeout=8)


def read(path):
    return path.read_text(encoding="utf-8-sig")


def install(cur):
    # 只取建表段和基础资料，排除旧脚本开头的切库/删库逻辑以及五笔样例订单。
    baseline = DB_DIR / "baseline"
    schema = read(baseline / "db_creation.sql")
    seed = read(baseline / "seed_data.sql")
    functions = read(DB_DIR / "migrations/phase3-a/function.sql")
    schema = schema[schema.index("CREATE TABLE Employee"):]
    seed = seed[seed.index("INSERT INTO Member "):seed.index("INSERT INTO SalesOrder ")]
    pricing = functions[:functions.index("CREATE OR ALTER FUNCTION teabar_api.fn_ReorderQty")]
    for script in (schema, seed, read(HERE / "schema.sql"), pricing):
        if re.search(r"(?im)^\s*(USE\b|(?:DROP|CREATE|ALTER)\s+DATABASE\b)", script):
            raise ValueError("建表或数据段中含库级操作")
        for batch in re.split(r"(?im)^\s*GO\s*$", script):
            if batch.strip():
                cur.execute(batch)
                while cur.nextset():
                    pass


def create(data, resume_empty=False):
    if not resume_empty:
        with closing(connect("master")) as master:
            if master.execute("SELECT DB_ID(?)", TARGET).fetchval() is not None:
                raise RuntimeError(f"{TARGET} 已存在，拒绝覆盖。用 --export 从现有库重新导出。")
            master.execute(f"CREATE DATABASE [{TARGET}]")
    with closing(connect(TARGET)) as conn:
        cur = conn.cursor()
        if cur.execute("SELECT DB_NAME()").fetchval() != TARGET:
            raise RuntimeError("目标库不匹配")
        if cur.execute("SELECT COUNT(*) FROM sys.objects WHERE is_ms_shipped=0").fetchval():
            raise RuntimeError("独立实验库不为空，拒绝写入")
        cur.execute("SET XACT_ABORT ON; SET NOCOUNT ON; SET ARITHABORT ON; BEGIN TRANSACTION")
        try:
            install(cur)
            for table, rows in zip(("#Calendar", "#Orders", "#Items"), data, strict=True):
                values = ",".join(f"JSON_VALUE(value,'$[{i}]')" for i in range(len(rows[0])))
                sql = f"INSERT {table} SELECT {values} FROM OPENJSON(CAST(? AS nvarchar(max)))"
                for start in range(0, len(rows), 1000):
                    cur.execute(sql, json.dumps(rows[start:start+1000], ensure_ascii=False))
            cur.execute(read(HERE / "load_history.sql"))
            while cur.nextset():
                pass
            validate(cur)
            cur.execute("COMMIT")
        except Exception:
            cur.execute("IF XACT_STATE()<>0 ROLLBACK")
            raise


def validate(cur):
    cur.execute(read(HERE / "checks.sql"))
    while cur.nextset():
        pass
    cur.execute(read(HERE / "feature_dataset.sql"))
    columns = [col[0] for col in cur.description]
    rows = cur.fetchall()
    actual = {(r.sales_date, r.product_id): r.sales_qty for r in rows}
    expected = {(START + timedelta(days=i), pid): 0 for i in range(DAYS) for pid in POPULARITY}
    receipts = {key: set() for key in expected}
    for day, pid, qty, oid in cur.execute("""
        SELECT CAST(o.order_time AS date), i.product_id, i.quantity, o.order_id
        FROM dbo.OrderItem i JOIN dbo.SalesOrder o ON o.order_id=i.order_id WHERE o.status=N'已完成'
    """):
        expected[day, pid] += qty
        receipts[day, pid].add(oid)
    if any(r.order_count != len(receipts[r.sales_date, r.product_id]) for r in rows):
        raise ValueError("商品每日去重订单数与逐行复算不符")
    if actual != expected or len(rows) != len(expected):
        raise ValueError("每日商品销量与逐行复算不符，或存在重复行、缺失行")
    return columns, rows


def write_csv(path, header, rows):
    with path.open("x", encoding="utf-8-sig", newline="") as file:
        writer = csv.writer(file)
        writer.writerow(header)
        writer.writerows(rows)


def export(out):
    with closing(connect(TARGET)) as conn:
        cur = conn.cursor()
        cur.execute("SET NOCOUNT ON; SET ARITHABORT ON")
        columns, rows = validate(cur)
        split = START + timedelta(days=72)
        train = [r for r in rows if r.sales_date < split]
        test = [r for r in rows if r.sales_date >= split]
        if len(train) != 288 or len(test) != 72 or train[-1].sales_date >= test[0].sales_date:
            raise ValueError("日期划分异常")
        out.mkdir(parents=True, exist_ok=False)
        for name, data in (("full_dataset", rows), ("train", train), ("test", test)):
            write_csv(out / f"{name}.csv", columns, data)
        for name, key in (("Calendar", "sales_date"), ("Product", "product_id"),
                          ("Recipe", "product_id,ingredient_id"), ("SalesOrder", "order_id"),
                          ("OrderItem", "item_id"), ("ItemSpec", "item_id,spec_type"),
                          ("ItemAddOn", "item_id,addon_id"), ("OrderItemIngredient", "item_id,ingredient_id"),
                          ("DailyStock", "stock_date,ingredient_id")):
            cur.execute(f"SELECT * FROM dbo.{name} ORDER BY {key}")
            write_csv(out / f"{name}.csv", [c[0] for c in cur.description], cur)
            print(name, cur.execute(f"SELECT COUNT(*) FROM dbo.{name}").fetchval())
        print(f"销量核对通过，{sum(r.sales_qty for r in rows)} 杯。训练 {len(train)} 行，测试 {len(test)} 行。")
        print(out)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--create", action="store_true", help="建新库并生成、验证、导出")
    mode.add_argument("--resume-empty", action="store_true", help="仅在回滚后的空实验库重试")
    mode.add_argument("--export", action="store_true", help="只读核对并重新导出")
    parser.add_argument("--out", type=Path, default=OUTPUT)
    args = parser.parse_args()
    if (args.create or args.resume_empty or args.export) and args.out.exists():
        parser.error("输出目录已存在，请用 --out 指定新目录")
    if not args.export:
        data = simulate()
        print(f"日期 {len(data[0])} 天，订单 {len(data[1])} 笔，明细 {len(data[2])} 行")
        if not (args.create or args.resume_empty):
            return
        create(data, args.resume_empty)
    export(args.out)


if __name__ == "__main__":
    main()
