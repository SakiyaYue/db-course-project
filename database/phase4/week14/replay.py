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
ROUND = DOC / "round1"
# This list is independent of the generator. Do not automatically trust new outputs.
REVIEWED = {
    "Q10": "2b987abe54bb0584772a4bc980686bffe4659d76cefda818ad793a360b804471",
    "Q11": "25e88fcac9067e23fc4266a8c4e4eb0234c6cd5cf8c61efe6da71dfb76d3285f",
    "Q12": "c96700deec09db41c007a7ce78a1e8af6ee8b2f6b162184bffcad3057c94f18a",
    "Q13": "458162565b158045b6b8acc40d48742cac37c3441924aa11de9498bfa56687ca",
    "Q14": "d592ecbb45d2283f398a5bbbdcab78aa0c62291b3c10624817b62bd8e28e00dc",
    "Q15": "176b62ecd15164cf720589475bef391bf276fd808b357c2cf5b7309f7dd0401a",
    "Q01": "07379c31ffcb72f19d8e10c01ab210c3545e3514dca026cf137783241e2add78",
    "Q02": "6bad3dfa595806a89108ddee9f532a841b59a76d3594a17c9eae3533a34c08c3",
    "Q03": "6a443e209efb426c6da9ac8dffc2ca3101f07862f3ac4332a4a527ff50595cd9",
    "Q04": "4753716ea2bcfca4fe02aa6b3d04ee1bc87f94a2d07c55f85c11ee2196035dc6",
    "Q05": "adcc909074cddcfdc5d0de004b0e3180da842154a9b4ecbaa654e290a0b661dc",
    "Q06": "0182ebe80ecdf4a3fb8f4b9f193ff7fa26a7b20e8fe44e7f95b0350a3cff68c7",
    "Q07": "dd81b8b880e657b4153feee0303f6cc674b1d9c8b05fc7b19b974875b7814497",
    "Q08": "9d560b1da2361dbf7ba24f73092d3bc583169985c33f4e7f21b9fe3e51747762",
    "Q09": "3b8ea2bd5f5ae165b16f6a682f4d99e6335963d35fdfd1b05b74e8416b664ad9",
}


def verified_inputs():
    for qid, messages in prompts():
        if qid not in REVIEWED:
            continue
        path = ROUND / "raw" / (qid + ".sql")
        raw = path.read_bytes()
        digest = sha256(raw).hexdigest()
        meta = json.loads(path.with_suffix(".json").read_text(encoding="utf-8"))
        source = sha256(json.dumps(messages, ensure_ascii=False).encode()).hexdigest()
        if digest != REVIEWED[qid] or digest != meta["raw_sha256"] or source != meta["input_sha256"]:
            raise ValueError(f"{qid} 输入或原文与审核版本不同")
        sql = raw.decode("utf-8")
        # Sanity check only. The exact reviewed file hashes above are the execution gate.
        code = re.sub(r"(?m)^\s*--[^\n]*", "", sql).strip().removesuffix(";")
        if (not re.match(r"^(SELECT|WITH)\b", code, re.I) or ";" in code or
                re.search(r"\b(INSERT|UPDATE|DELETE|DROP|ALTER|CREATE|MERGE|INTO|EXEC|EXECUTE|TRUNCATE)\b", code, re.I)):
            raise ValueError(f"{qid} 未通过只读检查")
        yield qid, sql, digest


def run(conn, qid, sql, digest):
    result = {"id": qid, "raw_sha256": digest, "compiled": False, "executed": False}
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
    args = parser.parse_args()
    if args.out.exists():
        raise FileExistsError("结果文件已存在，请用 --out 指定新文件")
    queries = list(verified_inputs())
    if not queries:
        raise ValueError("没有已审核的 SQL")
    conn = pyodbc.connect("DRIVER={ODBC Driver 18 for SQL Server};SERVER=localhost;"
                          f"DATABASE={DB};Trusted_Connection=yes;TrustServerCertificate=yes",
                          autocommit=True, timeout=5)
    try:
        conn.timeout = 20
        info = conn.execute("""SELECT DB_NAME(), CONVERT(varchar(32), SERVERPROPERTY('ProductVersion')),
                               compatibility_level FROM sys.databases WHERE name = DB_NAME()""").fetchone()
        if not info or info[0] != DB:
            raise ValueError("未连接到指定测试库")
        conn.execute("SET NOCOUNT ON; SET XACT_ABORT ON; SET LOCK_TIMEOUT 5000")
        report = {"utc": datetime.now(timezone.utc).isoformat(), "database": info[0],
                  "version": info[1], "compatibility_level": info[2],
                  "queries": [run(conn, *item) for item in queries]}
    finally:
        conn.close()
    args.out.parent.mkdir(parents=True, exist_ok=True)
    with args.out.open("x", encoding="utf-8") as f:
        json.dump(report, f, default=str, ensure_ascii=False, indent=2)


if __name__ == "__main__":
    main()
