"""第16周固定批次。只写预测表，库存只读。"""
import argparse
import hashlib
import math
from contextlib import closing
from decimal import Decimal as D, ROUND_CEILING
from pathlib import Path

import numpy as np
import pandas as pd
import pyodbc
import sklearn
from sklearn.linear_model import LinearRegression

HERE = Path(__file__).resolve().parent
W15 = HERE.parent / "week15"
TARGET = "TeabarDB_Phase4_Test"
MODELS = ["M0", "M1", "M2"]


def read(path):
    return path.read_text(encoding="utf-8-sig")


def frame(cur):
    return pd.DataFrame.from_records(cur.fetchall(), columns=[c[0] for c in cur.description])


def connect():
    return pyodbc.connect("DRIVER={ODBC Driver 18 for SQL Server};SERVER=localhost;"
                          f"DATABASE={TARGET};Trusted_Connection=yes;TrustServerCertificate=yes;",
                          timeout=8)


def check(ok, msg):
    if not ok:
        raise ValueError(msg)


def forecast(g, end, stop, model):
    # end 及之后不参与拟合。逐日回测允许使用截至前一日的真实销量。
    y = np.r_[g.sales_qty.to_numpy(float), np.nan]
    dow = np.r_[g.day_of_week, 7]  # 12月27日为普通周日
    holiday = np.r_[g.is_holiday, 0]
    lag = pd.Series(y).shift(1)
    week = lag.shift(6).to_numpy()
    if model == "M0":
        return week[end:stop]
    x = np.column_stack([np.arange(1, 92), holiday, *(dow == d for d in range(2, 8))])
    start = 0
    if model == "M2":
        start = 7
        x = np.column_stack([x, lag, week, lag.rolling(7).mean()])
    return LinearRegression().fit(x[start:end], y[start:end]).predict(x[end:stop])


def evaluate(df):
    groups = list(df.groupby("product_id"))
    scores, tests, results = [], [], []
    for pid, g in groups:
        for model in MODELS:
            for stage, a, b in [("validation", 58, 72), ("test", 72, 90)]:
                pred = forecast(g, a, b, model).clip(0)
                err = pred - g.sales_qty.to_numpy()[a:b]
                scores.append([pid, model, stage, abs(err).mean(), np.sqrt((err**2).mean())])
                if stage == "test":
                    for r, p in zip(g.iloc[a:b].itertuples(), pred):
                        tests.append([pid, r.sales_date, model, r.sales_qty, p, r.is_paused])
    scores = pd.DataFrame(scores, columns="product_id model stage mae rmse".split())
    valid = scores.query("stage=='validation' and model!='M0'")
    best = valid.groupby("model").mae.mean().idxmin()
    for pid, g in groups:
        s = scores.query("product_id==@pid and stage=='test' and model==@best").iloc[0]
        raw = float(forecast(g, 90, 91, best)[0])
        qty = max(raw, 0)
        results.append((pid, raw, qty, math.ceil(qty), float(s.mae), float(s.rmse)))
    return best, results, scores, pd.DataFrame(tests, columns="product_id date model actual predicted paused".split())


def suggest(rows, plans):
    details, suggestions = [], []
    for iid, group in rows.groupby("ingredient_id"):
        r = group.iloc[0]
        step = D(1) if r.unit == "个" else D("0.01")
        total = D(0)
        for item in group.itertuples():
            check(item.cups > 0, "缺少30日商品样本")
            used = (item.amount * plans[item.product_id] / item.cups).quantize(D("0.00000001"))
            details.append((item.product_id, iid, item.amount, int(item.cups), used))
            total += used
        demand = total.quantize(step, rounding=ROUND_CEILING)
        safety = (r.total / 14).quantize(step, rounding=ROUND_CEILING)
        suggestions.append((iid, demand, r.stock, safety, max(D(0), demand + safety - r.stock)))
    return suggestions, details


def run(conn, inject_failure=False):
    cur = conn.cursor()
    cur.execute("SET NOCOUNT ON; SET XACT_ABORT ON; SET ARITHABORT ON")
    cur.execute(read(HERE / "schema.sql"))
    rid = cur.execute("""
        INSERT dbo.prediction_run(prediction_date,train_start_date,train_end_date,dataset_version,
            model_name,model_version,status)
        OUTPUT inserted.run_id VALUES ('20261227','20260928','20261226','week15-20261226',
            'LinearRegression',?,'RUNNING')""", "w16-v1/sklearn-" + sklearn.__version__).fetchval()
    conn.commit()
    try:
        cur.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ")
        df = frame(cur.execute(read(W15 / "feature_dataset.sql")))
        # 第15周初始化检查要求现存量等于末日结余。预测时库存可变，只核对历史输入。
        reference = HERE.parents[2] / "doc/阶段四/第15周/data/full_dataset.csv"
        check(df.to_csv(index=False, lineterminator="\n") == read(reference),
              "数据库历史销量与第15周发布批次不一致")
        usage = frame(cur.execute(read(HERE / "ingredient_usage.sql")))
        for row in usage.itertuples():
            check(row.cups == df.loc[(df.product_id == row.product_id) &
                  (df.day_index > 60), "sales_qty"].sum(), "30日杯数不一致")
            check(row.total >= 0 and row.stock >= 0, "消耗或库存异常")
        check(not cur.execute("""
            SELECT TOP 1 i.item_id FROM dbo.OrderItem i JOIN dbo.SalesOrder o ON o.order_id=i.order_id
            WHERE o.status=N'已完成' AND o.order_time>='20261127' AND o.order_time<'20261227'
              AND NOT EXISTS(SELECT 1 FROM dbo.OrderItemIngredient x WHERE x.item_id=i.item_id)
        """).fetchone(), "原料快照缺失")
        version = hashlib.sha256((df.to_csv(index=False, lineterminator="\n") +
                                  usage.to_csv(index=False, lineterminator="\n")).encode()).hexdigest()
        check(len(df) == 360 and df.product_id.nunique() == 4 and
              df.groupby("product_id").sales_date.nunique().eq(90).all() and
              df.sales_qty.ge(0).all() and df.sales_qty.sum() == 16748 and
              df.drop(columns="pause_reason").notna().all().all(), "第15周销量批次异常")
        check(len(usage) == 36 and usage.ingredient_id.nunique() == 9 and
              set(usage.product_id) == set(df.product_id) and usage.notna().all().all(),
              "原料输入不完整")
        best, results, scores, tests = evaluate(df)
        advice, details = suggest(usage, {r[0]: r[3] for r in results})
        for table, rows in [("prediction_result", results), ("restock_suggestion", advice),
                            ("prediction_ingredient_usage", details)]:
            marks = ",".join(["?"] * (1 + len(rows[0])))
            cur.executemany(f"INSERT dbo.{table} VALUES ({marks})", [(rid, *r) for r in rows])
            if inject_failure:
                raise RuntimeError("TEST: failure after product insert")
        cur.execute("""UPDATE dbo.prediction_run SET finished_at=SYSDATETIME(),status='SUCCESS',
                    model_name=?,dataset_version=? WHERE run_id=?""", "LinearRegression-" + best, version, rid)
        conn.commit()
    except Exception as exc:
        conn.rollback()
        cur.execute("""UPDATE dbo.prediction_run SET status='FAILED',finished_at=SYSDATETIME(),
                    error_message=? WHERE run_id=?""", str(exc)[:950], rid)
        conn.commit()
        raise
    print("run", rid, best, "planned cups", sum(r[3] for r in results))
    return rid, df, usage, scores, tests


def export(conn, out, rid, df, usage, scores, tests):
    out.mkdir(parents=True, exist_ok=False)
    tables = dict(metrics=scores, backtest=tests, inputs=usage, history=df)
    for name in ["prediction_run", "prediction_result", "restock_suggestion", "prediction_ingredient_usage"]:
        tables[name] = frame(conn.cursor().execute(f"SELECT * FROM dbo.{name} WHERE run_id=?", rid))
    conn.commit()
    for name, data in tables.items():
        data.to_csv(out / (name + ".csv"), index=False, encoding="utf-8-sig", float_format="%.10f")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, help="导出至新目录")
    args = parser.parse_args()
    if args.out and args.out.exists():
        parser.error("导出目录已存在")
    with closing(connect()) as db:
        batch = run(db)
        if args.out:
            export(db, args.out, *batch)
