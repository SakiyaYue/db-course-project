# Phase 3 A／B SQL 联测交接

联测以 `NEW-TODO` 的 A、B 待办及对齐说明为准。A 版本为 `332fadc`，B 版本为 `6fcbce3`，合入本地 `phase3_ab_integration`。A 的业务 SQL、Flask 路由及页面沿用交付版。B 提供新 SQL 接口，共享安装层对接分类、库存审计和成交金额。 [A／B 对齐说明](../../NEW-TODO/AB-对齐说明.md) · [A 实现方案](../../NEW-TODO/A_相关文档/A-实现方案.md) · [B 交接](Phase3-B-交接.md)

## 接口和事务边界

| 环节 | 联测实现 |
| --- | --- |
| 付款、完成、退款 | A 的下单过程保存实付金额和原料需求快照。完成过程按原料编号扣库，再写完成状态及积分。B 的完成触发器校验合法流转、已扣减标记、正用量快照及明细实付合计。取消时 A 根据 `stock_state` 判定返库。 |
| 库存审计 | B 的 `trg_Ingredient_StockAudit` 是联装后的库存审计触发器。补货过程使用 B 的会话及事务绑定上下文。A 修改库存时继续传已有业务上下文，B 将「订单完成」写成「订单扣减」，保留退款、补库、盘点、调整的原有分类。每笔变动的库存写入与审计在同一事务。 |
| 操作身份 | 新流水用 `actor_user` 记录当前数据库用户，用 `original_login` 记录 SQL Server 原始登录。联装库保留 A 页面所读的 `actor_login` 口径。A 的历史记录保留已知的用户，原始登录未知时留空。人工调整沿用 A 已校验的员工编号。订单处理和 B 的补货没有员工来源时，`employee_id` 留空。 |
| 补货与历史 | 店长通过 `usp_CreateRestock`、`usp_ReceiveRestock` 创建及入库。单头加锁后按原料编号更新，每条计件输入均须为整数，再按原料汇总。库存、明细、单头及审计一起提交。A 的补货历史视图保留已有字段，纳入 B 的「补货入库」并加上 `reference_id`。 |
| 折扣与销售统计 | 商品使用 `Product.category_id` 关联 B 的主分类。优惠分类配置 `ProductCategory.discount_rate=0.80`，未配置时按 A 的会员规则或原价计算。联装首次导入 A 临时表里的显式优惠关联，发现同商品异分类或不同费率时停止，后续配置使用主分类。A 的销售汇总和 B 的窗口查询均以订单日期及已完成订单的 `OrderItem.paid_amount` 为准。 |

## 从独立测试库复现

在本分支的仓库根目录运行。使用与项目 README 相同的 Python 环境、SQL Server 和 ODBC 驱动。创建命令依次安装基线、v1.0、Web 账号、A 的正式迁移和 B 的 SQL 联接层。仅在 `TeabarDB_Phase3_AB_Test` 尚不存在时创建，已有联测库使用重放命令。

```bat
python -B database/admin/prepare_test_database.py --database TeabarDB_Phase3_AB_Test --output ..\Phase3-AB-setup.jsonl
set "TEABAR_TEST_DB=TeabarDB_Phase3_AB_Test"
python -B -m pytest -q -rP -p no:cacheprovider -o junit_logging=system-out --junitxml=..\Phase3-AB-pytest.xml
python -B database/admin/verify_web_permissions.py --database TeabarDB_Phase3_AB_Test --output ..\Phase3-AB-permissions.jsonl
```

已有联测库可用 `python -B database/admin/install_phase3_ab.py` 重装 B 对象和共享视图。要选用命名实例或不同驱动，安装和权限检查传对应的 `--server`、`--driver`，应用连接使用相同实例和驱动。联装要求使用 A 的正式结构和专用数据库连接。

只运行 SQL 联测及提交证据时，在相同环境下执行 `python -B -m pytest -q -rP -p no:cacheprovider tests/test_phase3_ab.py`。测试按用例装载及清理 `B3T` 保留编号，实际提交用例使用独立写连接和读连接，积分用例结束后恢复测试会员的初始积分。需要手工复现时，按 `fixture_reset.sql`、`fixture_setup.sql`、目标 `verify_*.sql` 的顺序运行。补货脚本会提交测试单，切换用例前重置夹具。 [SQL 入口](../../database/phase3/role-b/) · [pytest 联测入口](../../tests/test_phase3_ab.py)

## P／Q 验收与交接

| 验收场景 | 可重跑的断言 |
| --- | --- |
| 付款、完成及折扣 | P×2、Q×1，P 主分类八折、Q 会员九折。付款实付 25，P／Q 为 10／8。完成后另一连接读到 8／7、积分增加 25、两行扣减审计。重复完成报 52103。两组商品实付在 A 汇总和 B 排名分别为 16、9。 |
| 扣库后故障 | 测试触发器在观察到两笔扣减审计和 8／7 后抛出 52962。另一连接读到 P／Q 为 10／8、待取餐、原积分及零笔该订单审计。 |
| 退款与旧单 | 新单退款后库存保持 10／8。旧单退款按快照返 P×1，库存为 11／8，只有一条退款审计。已扣减旧单完成时不二次扣库。 |
| 零余额和非法完成 | P×10 恰好清零。此后缺货单保留待取餐，批量状态更新含非法订单时整批拒绝。 |
| 补货 | P×5 提交后为 15，单头、时间、明细与流水一致。重复入库报 52957。故障注入后恢复 P／Q 为 10／8、原始明细、待入库及零笔该单审计。调用者打开隐式事务时仍可独立提交，两个 0.50 的计件输入被拒绝。 |
| 窗口及递归 | 排名同额并列，指定三日累计为 30、30、90，移动均值为 14、14、30。复测起止日期、无销售日、分类多层关系、缺失节点与循环报错。 |

2026-12-05，本机 SQL Server 版本为 `17.0.1000.7`，联测库的 `READ_COMMITTED_SNAPSHOT` 关闭。v1.0 SQL 基线通过 184 项，联装后的全量 pytest 通过 255 项，包含 A 既有 Flask 路由及页面测试。重放安装器后，8 个 A／B pytest 用例全部通过，覆盖 24 个 SQL 脚本用例及独立连接的真实退款。数据库权限探针通过 26 项，使用 `EXECUTE AS USER` 模拟各角色。

证据保存在本地 `lab/local-results`。建库及基线结果见 `Phase3-AB-setup.jsonl`，全量回归见 `Phase3-AB-pytest.xml`，联测见 `Phase3-AB-sql-pytest.xml`，权限结果见 `Phase3-AB-permissions.jsonl`。安装器重放及历史分类迁移等检查见 `Phase3-AB-reinstall.jsonl` 和 `Phase3-AB-install-checks.jsonl`。

C 可沿用相同夹具和 SQL 入口开展两笔订单争抢库存、订单与补货写入等待、隔离及死锁实验，并整理 v2.0 发布材料。 [C 待办](../../NEW-TODO/C-待办清单.md)
