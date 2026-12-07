"""Replay C's SQL Server concurrency experiments on the A/B test database."""

import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack, closing
from datetime import datetime, timezone
import json
from pathlib import Path
import re
from time import monotonic, sleep

import pyodbc

from prepare_test_database import AB_TEST_TARGET, GO, ROOT, connection_string


SQL = ROOT / "database/phase3/role-c"
STEP = re.compile(r"^-- STEP (\w+)\s*$", re.MULTILINE)
SQL_ERROR = re.compile(r"\((\d+)\)")


def run(conn, sql, *params):
    result = []
    with closing(conn.cursor()) as cursor:
        cursor.execute(sql, *params)
        while True:
            if cursor.description:
                columns = [column[0] for column in cursor.description]
                result.append([dict(zip(columns, row)) for row in cursor.fetchall()])
            if not cursor.nextset():
                return result


def script(name):
    return (SQL / f"{name}.sql").read_text(encoding="utf-8-sig")


def expect(actual, expected):
    if actual != expected:
        raise AssertionError(f"expected {expected!r}, got {actual!r}")


class Lab:
    def __init__(self, sessions, observer, worker, report):
        self.sessions = sessions
        self.observer = observer
        self.worker = worker
        self.report = report
        self.case = None
        self.spids = {}
        self.rcsi = False

    def record(self, step, **data):
        self.case["events"].append({
            "step": step, "time_utc": datetime.now(timezone.utc).isoformat(timespec="milliseconds"), **data,
        })

    def start(self):
        for label, conn in self.sessions.items():
            session = run(conn, script("session"))[0][0]
            self.report["sessions"][label] = session
            self.spids[label] = session["session_id"]
            self.rcsi = session["rcsi"]
        if len(set(self.spids.values())) != 2:
            raise RuntimeError("A and B must be independent SQL Server sessions")

    def step(self, experiment, session, name, error=None):
        parts = STEP.split(script(f"{experiment}_{session}"))
        batches = dict(zip(parts[1::2], parts[2::2]))
        sql, = [batch for batch in GO.split(batches[name]) if batch.strip()]
        self.record(name, session=session, session_id=self.spids[session], action="start")
        try:
            rows = run(self.sessions[session], sql)
        except pyodbc.Error as exc:
            codes = [int(code) for code in SQL_ERROR.findall(str(exc))]
            self.record(name, session=session, session_id=self.spids[session],
                        action="error", sqlstate=exc.args[0], native_codes=codes, message=str(exc))
            if error is None or error not in codes:
                raise
            return None
        self.record(name, session=session, session_id=self.spids[session], action="end", results=rows)
        if error is not None:
            raise AssertionError(f"{name}: expected SQL Server error {error}")
        return rows

    def waiting(self, waiting_session, blocking_session, task):
        waiting_id = self.spids[waiting_session]
        blocking_id = self.spids[blocking_session]
        deadline = monotonic() + 8
        while monotonic() < deadline:
            requests, locks = run(self.observer, script("observe"), self.spids["A"], self.spids["B"])
            for request in requests:
                if (request["session_id"] == waiting_id and request["blocking_session_id"] == blocking_id
                        and (request["wait_type"] or "").startswith("LCK_M_")):
                    inventory_locks = [lock for lock in locks if lock["object_name"] == "Ingredient"]
                    if not any(lock["request_session_id"] == waiting_id and lock["request_status"] in ("WAIT", "CONVERT")
                               for lock in inventory_locks):
                        continue
                    self.record("lock_wait", waiter=waiting_session, blocker=blocking_session,
                                request=request, inventory_locks=inventory_locks)
                    return
            if task.done():
                task.result()
                break
            sleep(0.05)
        raise AssertionError(f"did not observe {waiting_session} waiting for {blocking_session} on Ingredient")

    def state(self, p, q, *, orders=None, restock=None):
        stock, order_rows, restock_rows, audit = run(self.observer, script("results"))
        self.record("verified_state", stock=stock, orders=order_rows, restock=restock_rows, audit=audit)
        expect([row["stock"] for row in stock], [p, q])
        by_order = {row["order_id"]: (row["status"], row["stock_state"]) for row in order_rows}
        for order_id, expected in (orders or {}).items():
            expect(by_order[order_id], expected)
        if restock is None:
            expect([(row["status"], row["received_at"], row["ingredient_id"], row["quantity"]) for row in restock_rows],
                   [("待入库", None, None, None)])
        else:
            expect([(row["status"], row["received_at"] is not None, row["ingredient_id"], row["quantity"])
                    for row in restock_rows], [("已入库", True, ingredient, quantity) for ingredient, quantity in restock])
        return audit

    def run_case(self, name, experiment, scenario, *args):
        self.case = {"case": name, "experiment": experiment, "events": []}
        self.report["cases"].append(self.case)
        run(self.observer, script("cleanup"))
        run(self.observer, script("setup"))
        self.state(10, 8)
        scenario(experiment, *args)
        for label, conn in self.sessions.items():
            depth = run(conn, "SELECT @@TRANCOUNT AS transaction_count")[0][0]["transaction_count"]
            self.record("transaction_count", session=label, transaction_count=depth)
            expect(depth, 0)
        self.case["result"] = "PASS"

    def write_wait(self, experiment, commit):
        self.step(experiment, "A", "A1")
        task = self.worker.submit(self.step, experiment, "B", "B1")
        self.waiting("B", "A", task)
        self.step(experiment, "A", "A2_commit" if commit else "A2_rollback")
        task.result(timeout=10)
        order_state = ("已完成", "已扣减") if commit else ("待取餐", "待扣减")
        audit = self.state(13 if commit else 15, 8, orders={"C3TORDER": order_state}, restock=[("C3TP", 5)])
        expect([row["stock_delta"] for row in audit], [-2, 5] if commit else [5])

    def dirty_read(self, experiment, mode):
        self.step(experiment, "A", "A1")
        step = f"B1_{mode}"
        if mode == "lock" or (mode == "committed" and not self.rcsi):
            task = self.worker.submit(self.step, experiment, "B", step)
            self.waiting("B", "A", task)
            self.step(experiment, "A", "A2")
            expect(task.result(timeout=10)[0][0]["stock"], 10)
        else:
            expect(self.step(experiment, "B", step)[0][0]["stock"], 15 if mode == "dirty" else 10)
            self.step(experiment, "A", "A2")
        expect(self.step(experiment, "B", "B2")[0][0]["stock"], 10)
        expect(self.state(10, 8), [])

    def repeatable_read(self, experiment, repeatable):
        first_step = "A1_repeatable" if repeatable else "A1_committed"
        expect(self.step(experiment, "A", first_step)[0][0]["stock"], 10)
        if repeatable:
            task = self.worker.submit(self.step, experiment, "B", "B1")
            self.waiting("B", "A", task)
            expect(self.step(experiment, "A", "A2")[0][0]["stock"], 10)
            self.step(experiment, "A", "A3")
            task.result(timeout=10)
        else:
            self.step(experiment, "B", "B1")
            expect(self.step(experiment, "A", "A2")[0][0]["stock"], 15)
            self.step(experiment, "A", "A3")
        self.state(15, 8, restock=[("C3TP", 5)])

    def deadlock_reverse(self, experiment):
        self.step(experiment, "A", "A1_reverse")
        self.step(experiment, "B", "B1_reverse")
        task = self.worker.submit(self.step, experiment, "A", "A2_reverse")
        self.waiting("A", "B", task)
        self.step(experiment, "B", "B2_reverse", error=1205)
        task.result(timeout=10)
        self.step(experiment, "A", "A3")
        audit = self.state(8, 7, orders={"C3TMULTI": ("待取餐", "待扣减")})
        expect([(row["ingredient_id"], row["stock_delta"]) for row in audit], [("C3TP", -2), ("C3TQ", -1)])

    def deadlock_ordered(self, experiment):
        self.step(experiment, "A", "A1_ordered")
        task = self.worker.submit(self.step, experiment, "B", "B1_ordered")
        self.waiting("B", "A", task)
        self.step(experiment, "A", "A3")
        task.result(timeout=10)
        audit = self.state(13, 12, orders={"C3TMULTI": ("已完成", "已扣减")},
                           restock=[("C3TP", 5), ("C3TQ", 5)])
        expect([(row["ingredient_id"], row["stock_delta"]) for row in audit],
               [("C3TP", -2), ("C3TQ", -1), ("C3TP", 5), ("C3TQ", 5)])

    def oversell(self, experiment):
        self.step(experiment, "A", "A1")
        task = self.worker.submit(self.step, experiment, "B", "B1", 52016)
        self.waiting("B", "A", task)
        self.step(experiment, "A", "A2")
        task.result(timeout=10)
        audit = self.state(4, 8, orders={"C3TSALE1": ("已完成", "已扣减"), "C3TSALE2": ("待取餐", "待扣减")})
        expect([(row["reference_id"], row["stock_delta"]) for row in audit], [("C3TSALE1", -6)])

    def run_all(self):
        self.start()
        cases = [
            ("write_wait_commit", "write_wait", self.write_wait, (True,)),
            ("write_wait_rollback", "write_wait", self.write_wait, (False,)),
            ("read_uncommitted", "dirty_read", self.dirty_read, ("dirty",)),
            ("read_committed", "dirty_read", self.dirty_read, ("committed",)),
            ("read_committed_lock", "dirty_read", self.dirty_read, ("lock",)),
            ("read_committed_reread", "repeatable_read", self.repeatable_read, (False,)),
            ("repeatable_read", "repeatable_read", self.repeatable_read, (True,)),
            ("deadlock_reverse", "deadlock", self.deadlock_reverse, ()),
            ("deadlock_ordered", "deadlock", self.deadlock_ordered, ()),
            ("oversell", "oversell", self.oversell, ()),
        ]
        for name, experiment, scenario, args in cases:
            self.run_case(name, experiment, scenario, *args)


def verify(args, report):
    conn_string = connection_string(args.server, AB_TEST_TARGET, args.driver)
    with ExitStack() as stack:
        observer = stack.enter_context(closing(pyodbc.connect(conn_string, autocommit=True, timeout=5)))
        run(observer, script("session"))
        run(observer, """
            DECLARE @lock_result INT;
            EXEC @lock_result = sys.sp_getapplock @Resource=N'phase3-c-fixtures',
                 @LockMode='Exclusive', @LockOwner='Session', @LockTimeout=0;
            IF @lock_result < 0 THROW 52970, N'C 并发实验正在运行。', 1;
        """)
        sessions = {
            label: stack.enter_context(closing(pyodbc.connect(conn_string, autocommit=True, timeout=5)))
            for label in ("A", "B")
        }
        for conn in (observer, *sessions.values()):
            conn.timeout = 40
        worker = ThreadPoolExecutor(max_workers=1)
        try:
            Lab(sessions, observer, worker, report).run_all()
        finally:
            # On failure a worker may still be waiting. Let SQL Server release it
            # through the bounded lock timeout before reusing that connection.
            worker.shutdown(wait=True)
            for conn in (*sessions.values(), observer):
                run(conn, script("restore_session"))
            run(observer, script("cleanup"))
            remaining = run(observer, """
                SELECT (SELECT COUNT(*) FROM dbo.Ingredient WHERE ingredient_id LIKE 'C3T%')
                     + (SELECT COUNT(*) FROM dbo.SalesOrder WHERE order_id LIKE 'C3T%')
                     + (SELECT COUNT(*) FROM dbo.RestockOrder WHERE restock_id LIKE 'C3T%')
                     + (SELECT COUNT(*) FROM dbo.StockAudit WHERE ingredient_id LIKE 'C3T%') AS fixture_rows
            """)[0][0]["fixture_rows"]
            report["remaining_fixture_rows"] = remaining
            expect(remaining, 0)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--server", default="localhost")
    parser.add_argument("--driver", default="ODBC Driver 18 for SQL Server")
    parser.add_argument("--output", type=Path, default=ROOT / "local-results/Phase3-C-concurrency.json")
    args = parser.parse_args()
    report = {"database": AB_TEST_TARGET, "sessions": {}, "cases": []}
    try:
        verify(args, report)
    except Exception as exc:
        report.update(result="FAIL", error=str(exc))
        raise
    else:
        report["result"] = "PASS"
    finally:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, ensure_ascii=False, indent=2, default=str) + "\n", encoding="utf-8")
    print(f"{len(report['cases'])} concurrency cases passed. Evidence: {args.output}")


if __name__ == "__main__":
    main()
