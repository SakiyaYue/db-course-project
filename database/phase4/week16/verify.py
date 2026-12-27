"""在专用实验库运行一次失败注入和两次成功预测。"""
import sys
from train_predict import (Path, HERE, D, check, closing, connect, export, frame, read,
                           run, suggest, forecast, np)

out = Path(sys.argv[1])
check(not out.exists(), "需要新目录")
with closing(connect()) as db:
    def stocks():
        return [tuple(r) for r in db.execute("SELECT ingredient_id,stock FROM dbo.Ingredient ORDER BY 1")]

    before = stocks()
    first = run(db)[0]
    try:
        run(db, inject_failure=True)
    except RuntimeError as exc:
        check(str(exc).startswith("TEST:"), str(exc))
    else:
        raise AssertionError("未触发模拟错误")
    batch = run(db)
    rid, df, usage, _, _ = batch
    audit = frame(db.cursor().execute("""
        SELECT r.run_id,r.status,r.dataset_version,r.error_message,
         (SELECT COUNT(*) FROM dbo.prediction_result WHERE run_id=r.run_id) products,
         (SELECT COUNT(*) FROM dbo.restock_suggestion WHERE run_id=r.run_id) ingredients,
         (SELECT COUNT(*) FROM dbo.prediction_ingredient_usage WHERE run_id=r.run_id) details
        FROM dbo.prediction_run r WHERE run_id BETWEEN ? AND ? ORDER BY run_id""", first, rid))
    check(audit.status.tolist() == ["SUCCESS","FAILED","SUCCESS"] and
          audit.iloc[1].error_message.startswith("TEST:") and
          audit.iloc[0].dataset_version == audit.iloc[2].dataset_version and
          audit[["products","ingredients","details"]].values.tolist() ==
          [[4,9,36],[0,0,0],[4,9,36]], "运行记录或回滚异常")
    cur = db.cursor().execute(read(HERE / "verify_prediction.sql"))
    check(cur.fetchval() == rid, "最新批次不符")
    while cur.nextset():
        cur.fetchall()
    check(before == stocks(), "库存发生变化")
    plans = dict((p, n) for p,n in db.execute(
        "SELECT product_id,planned_qty FROM dbo.prediction_result WHERE run_id=?", rid))
    usage_copy = usage.copy()
    usage_copy.loc[usage_copy.ingredient_id=="I004","stock"] = D("10000")
    low = suggest(usage_copy, plans)[0]
    milk = next(r for r in low if r[0]=="I004")
    check(milk[4] == milk[1]+milk[3]-D("10000") > 0, "低库存异常")
    g = df[df.product_id=="P001"].copy()
    for model in ["M0","M1","M2"]:
        pred = forecast(g,72,73,model)
        altered = g.copy()
        altered.loc[altered.day_index>72,"sales_qty"] = 999
        np.testing.assert_allclose(pred, forecast(altered,72,73,model))
    export(db, out, *batch)
    audit.to_csv(out/"audit.csv",index=False,encoding="utf-8-sig")
    print("PASS", first,rid,milk)
