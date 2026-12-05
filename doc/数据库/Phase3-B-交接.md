# Phase 3 组员 B 交接

B 负责库存审计、订单完成校验、补货入库、窗口查询和分类递归。本阶段以 SQL Server 脚本交付。范围按 [B 待办](../../NEW-TODO/B-待办清单.md) 和 [A／B 对齐说明](../../NEW-TODO/AB-对齐说明.md)。

使用 A 的正式过程验收时，从 [Phase 3 A／B 联测](Phase3-AB-联测.md) 安装专用数据库。本页的独立安装步骤验证 B 模块。

## 安装和复现

| 顺序 | 脚本 | 内容 |
| --- | --- | --- |
| 1 | [schema.sql](../../database/phase3/role-b/schema.sql) | B 的补货、审计和分类结构。原商品的分类允许为空，审计保留原料编号快照。 |
| 2 | A 的订单迁移 | 提供 `SalesOrder.stock_state NVARCHAR(12)`。B 单独验收时只在专用库跑 [test_stock_state.sql](../../database/phase3/role-b/test_stock_state.sql)，该脚本会标记测试适配列。集成时在干净副本上使用 A 的正式迁移。 |
| 3 | [trigger.sql](../../database/phase3/role-b/trigger.sql) | 两个触发器和仅供受控过程调用的审计上下文接口。 |
| 4 | [restock_transaction.sql](../../database/phase3/role-b/restock_transaction.sql)、[window_query.sql](../../database/phase3/role-b/window_query.sql)、[recursive_query.sql](../../database/phase3/role-b/recursive_query.sql) | 补货事务和两个查询入口。 |

从仓库根目录运行。建库工具只在目标库不存在时使用，已有测试库从 `fixture_reset.sql` 开始重置。现有 Phase 1 和 Phase 2 库供基线或既有开发使用。

~~~powershell
python -B database/admin/prepare_test_database.py --database TeabarDB_Phase3_B_Test --output ../local-results/Phase3-B-setup.txt
$b = 'database/phase3/role-b'
$scripts = @('schema.sql', 'test_stock_state.sql', 'trigger.sql', 'restock_transaction.sql',
             'window_query.sql', 'recursive_query.sql', 'fixture_reset.sql', 'fixture_setup.sql',
             'verify_audit.sql', 'verify_restock.sql', 'verify_queries.sql')
foreach ($script in $scripts) {
    sqlcmd -S localhost -E -C -d TeabarDB_Phase3_B_Test -b -I -f 65001 -i "$b/$script"
    if ($LASTEXITCODE -ne 0) { throw "Phase 3 B 脚本失败：$script" }
}
~~~

保留顺序运行。补货测试会提交一笔真实测试单，重复验收前执行 `fixture_reset.sql` 和 `fixture_setup.sql`。夹具使用 `B3T` 前缀，P、Q 为 `B3TP` 和 `B3TQ`，初始余额 10、8。商品使用一杯消耗一件对应原料的配方。订单 `B3TO` 需要 P×2、Q×1，`B3TO0` 用尽 P，`B3TOOLD` 模拟存量已扣减订单，`B3TOBAD` 缺少明细。SQL 错误即停止运行，复跑前重置专用夹具。

## 补货、窗口和递归调用

补货入口接受店长或数据库管理员身份。先建待入库单，再提交人工填写的原料数量。输入按原料汇总，入库过程锁定单头并按原料键顺序逐项更新。提交结果返回单号、状态和入库时间。原料、明细、单头和流水在同一个事务中修改。已有外层事务时，由调用者决定提交或回滚，失效事务需要完整回滚。

~~~sql
EXEC teabar_api.usp_CreateRestock 'B3TRDEMO';
DECLARE @lines teabar_api.RestockLines;
INSERT @lines(ingredient_id, quantity) VALUES ('B3TP', 2), ('B3TP', 3);
EXEC teabar_api.usp_ReceiveRestock 'B3TRDEMO', @lines;

EXEC teabar_api.usp_SalesWindows '2026-10-04', '2026-10-06';
EXEC teabar_api.usp_CategoryDescendants 'B3TR';
~~~

`usp_SalesWindows` 依次返回商品成交额排名、日累计销售及三日移动平均。排名使用 `DENSE_RANK`，同额并列。数据取已完成订单的 `order_time` 和成交快照，起止日均纳入。累计只从请求首日开始，移动平均包含当前日和前两个自然日，无销售日计为零。分类查询返回指定分类的后代，子节点从第 1 层开始。路径包括起点，叶子和不存在的起点返回空集，遇到循环抛错。

## A 调用 B 的审计接口

`StockAudit` 每行记录原料、前后库存、差额、时间、操作类型、相关单号、可选员工和原因，以及原始数据库登录与当前数据库用户。SQL 模块内部使用事务级审计上下文表传值。业务角色无权直接创建审计上下文或写审计表。

| 调用点 | `operation` | `reference_id` |
| --- | --- | --- |
| A 完成新订单实际扣库 | `订单扣减` | 订单号 |
| A 为已扣减的旧单退款返库 | `订单退款` | 订单号 |
| A 手工补库、盘点或调整 | `补库`、`盘点`、`调整` | 可空，有来源单号时填写 |
| B 确认补货单入库 | `补货入库` | 补货单号 |

B 的入库过程在修改库存之前调用 `teabar_api.usp_BeginStockAudit`。参数为 `@operation`、`@context_id OUTPUT`、可选 `@reference_id`、`@employee_id` 和 `@reason`。A 继续通过已有的 `usp_ApplyStockDelta` 传入业务上下文，B 的触发器读取并转换相应操作。受控过程核验提供的员工编号和在职状态。无员工来源时留空，SQL Server 记录数据库调用者。

B 在提交前调用 `teabar_api.usp_EndStockAudit @context_id`，嵌套调用退出后恢复外层事务上下文。A 侧过程在成功和失败时均恢复会话值。事务失败时按保存点或完整事务回滚，随之撤销库存变动和流水。A 的正式完成分支将 `stock_state` 设置为「已扣减」后将订单推进到「已完成」。已扣减的旧单可正常完成，新单缺货由 A 报错，未扣减的新单退款时没有库存流水。B 的订单完成触发器校验状态、明细、快照、实付金额和扣减标志。

| 编号 | 含义 |
| --- | --- |
| 52950–52951 | 安装前提或内部审计上下文不符合约定 |
| 52952–52953 | 非法或重复完成，或完成所需的明细、金额、快照和库存标记不完整 |
| 52954–52957 | 单号或单据无效、补货输入无效、库存精度溢出、已经入库 |
| 52958–52959 | 销售日期无效、分类成环 |

## 验收记录和后续联测

| 验证项 | 2026-12-05 实测 |
| --- | --- |
| v1.0 基线 | 专用库从零安装，v1.0 SQL 回归 **184／184**。冻结库指纹一致。 |
| 库存和订单触发器 | 初始化、单行和批量变更、权限拒绝、上下文嵌套、合法完成、已扣减旧单、库存归零、直接完成和重复完成拒绝、批量失败回滚均通过。订单部分使用 B 测试夹具驱动正式 B 触发器。 |
| 补货事务 | 实际店长角色完成 P 从 10 到 15。重复入库返回 52957。状态写入前的故障回滚保留原明细，库存、单头和审计恢复。非法输入、容量溢出、权限和外层回滚通过。 |
| 销售与分类 | 样例商品并列第 1，成交额均为 45。三个自然日的销售额为 30、0、60，累计为 30、30、90，三日均值为 14、14、30。空销售及日期边界通过。分类根、子、叶、缺失和成环结果符合预期。 |
| 双会话重复入库 | 会话 80 持有测试单写事务，会话 81 出现 `LCK_M_U` 等待。80 提交后 81 收到 52957。P 只增加 5，从 15 到 20，单据只有一条补货审计。测试库 RCSI 关闭。 |

独立 B 验收的执行日志保存在本地 `lab/local-results/Phase3-B-setup.txt`、`Phase3-B-verification.json`、`Phase3-B-sqlcmd.txt` 和 `Phase3-B-concurrency.json`。A 的正式过程、P／Q、状态、积分和审计见 [Phase 3 A／B 联测](Phase3-AB-联测.md)。C 的锁等待、隔离和死锁实验使用相同的 P/Q 夹具，按 [C 待办](../../NEW-TODO/C-待办清单.md) 留存会话证据。

安装 A 的正式迁移和业务过程后，重置夹具并运行 [verify_ab_integration.sql](../../database/phase3/role-b/verify_ab_integration.sql)。它使用正常会员和店长身份调用 A 的支付、完成和退款入口，核对付款快照、扣减顺序、重复完成、库存归零和不足、积分及旧单返库。测试专用触发器在观察到 A 扣库和 B 审计后制造故障，验证整个订单回滚。所有用例回滚到夹具初始状态。使用 B 测试适配列的库会返回 52960，正式联测以真实 A 过程的结果为准。

重做同单并发实验时，先重置夹具。会话一对 `B3TRWAIT` 调用补货过程时用外层 `BEGIN TRANSACTION`，加 P×5 后暂不提交。会话二对同一单重复调用，观察等待。会话一提交后，会话二应收到 52957，核对只增加 5 和一条审计。重置后也可让会话一回滚，此时会话二可成功处理同一待入库单。
