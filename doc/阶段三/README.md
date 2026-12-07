# 阶段三复现与交付

在仓库根目录运行。使用项目 README 中的 Python、ODBC Driver 18 和 SQL Server 环境。数据库操作使用 Windows 身份验证。建库需要建库权限；双会话实验需要专用库的测试数据和角色模拟权限，以及读取本机阻塞和锁信息的权限。在 SQL Server 2022 及更新版本上，锁信息可由具备 `VIEW SERVER PERFORMANCE STATE` 的账号观察。

## 从 v1.0 基线重放

首次创建专用联测库。安装器依次装载表结构、样例、v1.0 迁移和基线回归、Web 账号、A 的过程与函数、B 的触发器与分析查询，以及双方的对接对象。建立新库和同时运行其他回归前，应先结束当前联测。

```powershell
python -B database/admin/prepare_test_database.py --database TeabarDB_Phase3_AB_Test
```

已有同名联测库时，先运行 `python -B database/admin/install_phase3_ab.py`，刷新订单过程、B 的对象和联测视图，再运行回归。

将 Web 回归明确指向这个库，再重跑全量测试和 C 的并发实验。全部脚本以 `localhost` 和 ODBC Driver 18 为默认值，使用命名实例时为安装器和实验脚本提供 `--server`，并在应用连接配置中使用相同实例。不同驱动同理。

```powershell
$env:TEABAR_TEST_DB = 'TeabarDB_Phase3_AB_Test'
python -B -m pytest -q -p no:cacheprovider --junitxml=local-results/Phase3-C-regression.xml
python -B database/admin/verify_phase3_c.py --output local-results/Phase3-C-concurrency.json
python -B database/admin/verify_web_permissions.py --database TeabarDB_Phase3_AB_Test --output local-results/Phase3-C-permissions.jsonl
```

双会话运行器使用两个独立业务连接和一个只读观察锁的连接。它在每轮装载并重置 `C3T` 实验数据，检查业务结果及两边的 `@@TRANCOUNT`，清理后检查剩余行数。预期的 SQL Server 错误也写入结果文件。手工实验使用同一批编号，需与自动重放分开运行。

## 在 SSMS 手工执行

打开三个连接 `TeabarDB_Phase3_AB_Test` 的窗口，分别用作会话 A、会话 B 和观察窗口。每个窗口执行 [session.sql](../../database/phase3/role-c/session.sql)，记下两个业务会话的 `@@SPID`。在观察窗口中将 [observe.sql](../../database/phase3/role-c/observe.sql) 的两个问号替换成这两个数字，供阻塞期间查询。

实验会话统一使用 `IMPLICIT_TRANSACTIONS OFF`，由脚本显式控制提交和回滚。另有订单完成专项回归开启隐式事务，分别核对过程独立提交和调用方回滚两种情况。

每个场景开始前，在观察窗口先执行 [cleanup.sql](../../database/phase3/role-c/cleanup.sql)，再执行 [setup.sql](../../database/phase3/role-c/setup.sql)。P 为 `C3TP`，库存 10，Q 为 `C3TQ`，库存 8。A、B 文件用 `STEP` 分段。每次只选中表中指定的段运行。写入等待处要保持等待窗口运行，再切到观察或持锁窗口继续。手工步骤超过 30 秒时可为新会话设置更长的 `LOCK_TIMEOUT`。

| 场景 | 会话 A | 会话 B | 交替执行与预期 |
| --- | --- | --- | --- |
| 订单提交与补货写入等待 | [write_wait_A.sql](../../database/phase3/role-c/write_wait_A.sql) | [write_wait_B.sql](../../database/phase3/role-c/write_wait_B.sql) | A1 完成订单但保留事务，B1 补 P×5 并等待。记录 B 的锁，再执行 A2_commit 放行 B。P=13，订单完成，补货单已入库。 |
| 订单回滚与补货写入等待 | 同上 | 同上 | 重置后执行 A1、B1，记录 B 的锁。执行 A2_rollback，P=15，订单仍待取餐，补货单已入库。 |
| 脏读与已提交读 | [dirty_read_A.sql](../../database/phase3/role-c/dirty_read_A.sql) | [dirty_read_B.sql](../../database/phase3/role-c/dirty_read_B.sql) | A1 补 P×5 不提交，B1_dirty 读取 15，A2 回滚后 B2 读取 10。重置，改运行 B1_committed，RCSI 关闭时 B 先等待，开启时 B 直接读已提交的 10。可再重置并用 B1_lock 观察强制锁定读。 |
| 不可重复读 | [repeatable_read_A.sql](../../database/phase3/role-c/repeatable_read_A.sql) | [repeatable_read_B.sql](../../database/phase3/role-c/repeatable_read_B.sql) | A1_committed 读取 10，B1 入库并提交，A2 在同一事务读到 15，A3 提交。 |
| 可重复读 | 同上 | 同上 | 重置后 A1_repeatable 读取 10，B1 等待。A2 仍读取 10，A3 提交，B 完成后 P=15。 |
| 反向更新死锁 | [deadlock_A.sql](../../database/phase3/role-c/deadlock_A.sql) | [deadlock_B.sql](../../database/phase3/role-c/deadlock_B.sql) | A1_reverse 持有 P，B1_reverse 持有 Q，A2_reverse 请求 Q 并等待。保存锁记录，执行 B2_reverse 请求 P。B 优先级较低，预期收到 1205。A2 返回后执行 A3，P/Q=8/7，B 的试验写入被回滚。 |
| 一致顺序对照 | 同上 | 同上 | 重置后 A1_ordered 调用真实订单过程并保留事务，B1_ordered 调用真实补货过程。观察 B 等待，运行 A3 后 B 提交。P/Q=13/12，订单和补货单均成功。 |
| 两个订单争抢库存 | [oversell_A.sql](../../database/phase3/role-c/oversell_A.sql) | [oversell_B.sql](../../database/phase3/role-c/oversell_B.sql) | A1 完成第一单并保留事务，B1 尝试完成第二单。观察等待，A2 提交后 B 收到库存不足错误 52016。第一单已完成，第二单待取餐，P=4。 |

死锁组的反向顺序步骤直接更新两条测试原料，用于控制加锁顺序。一致顺序组通过正式订单和补货过程执行，验证同一对原料上的普通等待和最终提交。

在观察窗口执行 [results.sql](../../database/phase3/role-c/results.sql)，记录业务状态和库存流水。锁结果中的 `Ingredient` 物理资源结合各步骤的原料编号判读。完成后在两个业务窗口运行 [restore_session.sql](../../database/phase3/role-c/restore_session.sql)，确认事务计数为 0，再由观察窗口清理测试数据。若查询已取消，仍需检查其会话的事务状态。

## 交付索引

| 内容 | 入口 |
| --- | --- |
| A 的过程、函数和订单事务 | [实现方案](../../NEW-TODO/A_相关文档/A-实现方案.md)、[SQL](../../database/migrations/phase3-a/)、[测试和人工核对记录](../../NEW-TODO/A_相关文档/A-ai_log.md) |
| B 的触发器、窗口与递归查询、补货事务 | [B 交付与实测输出](../../NEW-TODO/_B/README.md)、[SQL](../../database/phase3/role-b/) |
| 双会话实验及验收证据 | [C 的脚本](../../database/phase3/role-c/)、[自动运行器](../../database/admin/verify_phase3_c.py)、[验收结果](结果/README.md) |
| 阶段总结及 AI 使用 | [阶段报告](阶段报告.md)、[阶段三 AI 使用记录](ai_log.md) |
