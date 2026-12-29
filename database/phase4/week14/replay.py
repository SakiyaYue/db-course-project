"""Replay only this round's pre-reviewed SQL bytes in the isolated test database."""
import argparse
from datetime import datetime, timezone
from hashlib import sha256
import json
from pathlib import Path
import re

import pyodbc

from generate import DOC, ROOT, prompts


DB = "TeabarDB_Phase2_Test"
# 固定已人工核对的两轮原文，不能直接执行新生成的回复。
REVIEWED = {
    1: {
        "Q01": "83e28113eb0c43b8efdbdf414f42426494f735298ac5bf3be71467e8ab4af861",
        "Q02": "076f7a548ced0077cf79214b2cc82bd3e2a25a91433ce5bd4c8af61accf95dbb",
        "Q03": "69c650af4df532f882e94bd53545e6623e844efe2281a3b57af4aa6e65f8af00",
        "Q04": "a291ee8e5f8bde84b1311e9e1fea15841d8528a86356643def00d912cb73c9c4",
        "Q05": "ca4f87c53e38dbaefe95a87c96da54a75defe8eb0f037ebedcf9ecca1ff5c626",
        "Q06": "664e81e7cb7ecaf43f7375e658aa7240405cf224631dc322301e8daf562011ca",
        "Q07": "0950e8419b3e20286570cf0ed0af033e1c10e952b412910cfd026481c07834ca",
        "Q08": "a611fdad0f3bfbf6405884b37cc3eb2f4ee0f64ce4f31921aa8b0ef8f98430cf",
        "Q09": "8e47b4f0c224ed7887f704d6f371ff9700d179de9780a3bccd39f555fa0cbd90",
        "Q10": "2348804f8fc51767e29d1911d69be3b5fcdafdac6b8bf382b7b9164db2f6b623",
        "Q11": "44b8c8929a1ca624421db15816d5a561a377abc50b4a1e48960291bab7cb21d2",
        "Q12": "65df0a3453a7ded803ad2ec896803952609318e50332c4c29fdae7ecac22a0ba",
        "Q13": "f0644c0f5299f380531586bd49673b7fadd6d377b259c762ee49a521b510b9bc",
        "Q14": "d2dd748b6d8363f4e38348f3397e53692325a48b02595bb9480b0cab5ed97296",
        "Q15": "0cceb62c30e85eae252a27054a9affb490e0c7dcf22ceb832129d456cd06e228",
    },
    2: {
        "Q01": "c99e9cbf26ba4cc4a5a898760860de5e975ceff79c7c187234124877d80f534e",
        "Q02": "15da83531fd739230f216a22b5f9c9ddc84a0b40e38ada9a13a83e707c858788",
        "Q03": "f478c15902ab6a8cac4021a608701c8ceb6433dbd11013de4d20fa2c85a0e58d",
        "Q04": "f9429a02d7e3e764e208a0b2f58f0ca816325a671f412d09d000b68c6c663947",
        "Q05": "ae46bb1cd7182583a711d7a1c7e7b4a3addf317f8eaa52db62489ef12b5aafdd",
        "Q06": "e3e131adc0f6c123126d548ba568285df61ac472d5cca4db56b936038ba3a9bf",
        "Q07": "3902dabfac5e459317e130dae64781f9c151d196fbca320849dcbae6602488f5",
        "Q08": "12377c0de1a708d39d7a3dbb8000008dea8df1b335c5d4961b926af4c6da167b",
        "Q09": "61dac394b080af66efdaaff60d0b58e199664b6035d4b292fa7355ca37d9456e",
        "Q10": "a781955cc0b4d622af661e912807eaf8e500de4976513fc65b9a2baff96f55c4",
        "Q11": "05c8687e34b05b5a0dde96b5f4ff21849e37e3ff7bb8785a323a11d88ec2ff65",
        "Q12": "911fb31edb32fc3534af8c318a8076d20ffb45e344c2a54287d9115bbcd6ee58",
        "Q13": "8a5e7a5735befce27a5a3cfd2b4a82bfccdff78c539de21e44049d9789c95516",
        "Q14": "409896caa62768d1f0c9fd2df280f4bb04e4400eb8852d04e859801c6d82a90a",
        "Q15": "4b42f19d8f96c858f38b38f5e255c9f43e2c1619c8614e238e65209247ecd3cb",
    },
}


def verified_inputs(version):
    folder = DOC / f"deepseek-v{version}"
    template = DOC / f"prompt_v{version}.md"
    for qid, messages in prompts(template):
        path = folder / "raw" / (qid + ".sql")
        raw = path.read_bytes()
        digest = sha256(raw).hexdigest()
        meta = json.loads(path.with_suffix(".json").read_text(encoding="utf-8"))
        source = sha256(json.dumps(messages, ensure_ascii=False).encode()).hexdigest()
        if digest != REVIEWED[version][qid] or digest != meta["raw_sha256"] or source != meta["input_sha256"]:
            raise ValueError(f"第 {version} 轮 {qid} 输入或原文与审核版本不同")
        sql = raw.decode("utf-8")
        fenced = sql.startswith("```sql\n") and sql.endswith("\n```")
        if fenced:
            sql = sql[7:-4]
        code = re.sub(r"(?m)^\s*--[^\n]*", "", sql).strip().removesuffix(";")
        if (not re.match(r"^(SELECT|WITH)\b", code, re.I) or ";" in code or
                re.search(r"\b(INSERT|UPDATE|DELETE|DROP|ALTER|CREATE|MERGE|INTO|EXEC|EXECUTE|TRUNCATE)\b", code, re.I)):
            raise ValueError(f"{qid} 未通过只读检查")
        yield qid, sql, digest, fenced


def run(conn, qid, sql, digest, fenced):
    result = {"id": qid, "raw_sha256": digest, "compiled": False, "executed": False}
    result["markdown_removed"] = fenced
    result["executed_sha256"] = sha256(sql.encode()).hexdigest()
    cur = conn.cursor()
    try:
        cur.execute("BEGIN TRANSACTION")
        # Bind names and check the result schema without executing the generated query.
        shape = cur.execute("""
            SELECT name, error_number, error_message
            FROM sys.dm_exec_describe_first_result_set(CAST(? AS nvarchar(max)), NULL, 0)
            ORDER BY column_ordinal
        """, sql).fetchall()
        if not shape or shape[0][1]:
            result["error"] = shape[0][2] if shape else "没有查询结果集"
        else:
            result["compiled"] = True
            cur.execute(sql)
            result["columns"] = [col[0] for col in cur.description]
            rows = cur.fetchall()
            result["rows"] = [list(row) for row in rows]
            result["executed"] = True
    except pyodbc.Error as exc:
        result["error"] = str(exc)
    finally:
        cur.close()
        depth = conn.execute("SELECT @@TRANCOUNT").fetchval()
        if depth:
            conn.execute("ROLLBACK TRANSACTION")
        result["transaction_depth"] = [depth, conn.execute("SELECT @@TRANCOUNT").fetchval()]
        if result["transaction_depth"] != [1, 0]:
            raise RuntimeError(f"{qid} 事务状态异常")
    print(qid, result.get("error", f"{len(result.get('rows', []))} rows"), flush=True)
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=Path, default=ROOT / "local-results/week14-replay.json")
    parser.add_argument("--database", choices=[DB, "TeabarDB_Phase3_AB_Test"], default=DB)
    args = parser.parse_args()
    if args.out.exists():
        raise FileExistsError("结果文件已存在，请用 --out 指定新文件")
    queries = {v: list(verified_inputs(v)) for v in (1, 2)}
    conn = pyodbc.connect("DRIVER={ODBC Driver 18 for SQL Server};SERVER=localhost;"
                          f"DATABASE={args.database};Trusted_Connection=yes;TrustServerCertificate=yes",
                          autocommit=True, timeout=5)
    try:
        conn.timeout = 20
        info = conn.execute("""SELECT DB_NAME(), CONVERT(varchar(32), SERVERPROPERTY('ProductVersion')),
                               compatibility_level FROM sys.databases WHERE name = DB_NAME()""").fetchone()
        if not info or info[0] != args.database:
            raise ValueError("未连接到指定测试库")
        conn.execute("SET NOCOUNT ON; SET XACT_ABORT ON; SET LOCK_TIMEOUT 5000")
        counts = dict(conn.execute("SELECT status, COUNT(*) FROM dbo.SalesOrder GROUP BY status").fetchall())
        report = {"utc": datetime.now(timezone.utc).isoformat(), "database": info[0],
                  "version": info[1], "compatibility_level": info[2], "orders": counts,
                  "rounds": {v: [run(conn, *item) for item in batch] for v, batch in queries.items()}}
    finally:
        conn.close()
    args.out.parent.mkdir(parents=True, exist_ok=True)
    with args.out.open("x", encoding="utf-8") as f:
        json.dump(report, f, default=str, ensure_ascii=False, indent=2)


if __name__ == "__main__":
    main()
