# C 第八至第十部分：测试计划与证据标准

范围：已实现的四角色 Web 业务、数据库事务与权限、错误体验。使用独立 `TeabarDB_Phase2_Test`，应用通过 Windows 集成连接后切换 `web_*` 数据库用户。此范围不冒充真实受限服务器登录部署或新电脑复现。

## 用例模板

每个用例填写以下字段；浏览器实测记录见 `results/phase2/c-acceptance/cases.json`，回归逐项结果见同目录 `logs/01-all-regression-results.json`。

| 字段 | 填写要求 |
| --- | --- |
| 编号 / 分类 / 角色 | N=正常、F=失败、D=数据库权限；序号唯一 |
| 前置状态 | 库版本、登录角色、订单状态、必要库存/积分条件 |
| 输入 | 商品/规格/加料/数量、目标状态、非法值；禁止记录密码、Cookie、CSRF 或连接凭据 |
| 操作 | 浏览器步骤、直接 HTTP 请求或 SQL 身份探针；明确是否绕过隐藏按钮 |
| 预期 | HTTP/页面反馈、状态变化、数据库写入/拒绝规则 |
| 实际 | 成功/失败及断言证据，不能将“没有报错”当作通过 |
| 数据库变化 | 库存、积分、订单/明细/快照；失败场景要求全状态无变化 |
| 证据路径 | 截图、请求日志、数据库摘要、pytest 用例名 |

## 正常流程矩阵

| 编号 | 前置 / 输入与操作 | 预期 | 实测证据 |
| --- | --- | --- | --- |
| N01 | membera 登录，打开菜单 | 成功，读取可售目录 | N01 截图及菜单/登录请求日志 |
| N02 | 选择规格、一个加料，两条商品明细数量 1 和 2，付款成功 | 订单与 2 明细提交，规格/加料/消耗快照存在；扣库精确等于快照汇总 | N02 截图、`database/N02-member-order-pass.json` |
| N03 | clerk1 查看 N02 订单 | 可见订单与配置/消耗详情 | N03 截图 |
| N04–N06 | 排队中→制作中→待取餐→已完成 | 状态逐步保存；M001 首次增加 floor(total_amount) 积分 | N04–N06 截图、N02 数据库记录含前后积分 |
| N07 | membera 再下单，排队时退款 | 已取消；库存精确恢复下单前值 | N07 截图及 cases.json 库存前后值 |
| F01/F02 | 重复完成 / 重复退款 | 409；不重复积分/返库 | 对应截图、完整业务状态摘要相等 |

## 非法输入、越权和事务矩阵

| 编号/测试入口 | 输入/操作 | 预期与数据库变化 | 证据 |
| --- | --- | --- | --- |
| F03/F04 | guestb 读取/退款 membera 的订单 | 404/403；所有业务状态不变 | 浏览器截图、cases.json、请求日志 |
| F05/F06 | 顾客访问员工页面；匿名访问维护中心 | 403；匿名转登录 | 截图与请求日志 |
| F07/F08/F09 | clerk1 直接 POST 补库/改价，直接 GET 工资 | 403；不依赖隐藏按钮 | 截图与请求日志 |
| D01–D05 | 会员直接改积分；店员执行补库、改价、读工资；店长改快照 | 数据库用户权限拒绝；事务回滚 | `test_web_identity_direct_sql_is_denied` 的参数化结果及 26 项权限探针 |
| F10/F11 | 绕过浏览器必选校验，提交漏选/不存在规格 | 400；无订单、明细、快照、库存或积分变化 | 截图、cases.json 全状态摘要 |
| F12 | 临时将 P001 配方原料库存设为 0，提交两条明细 | 409；整单回滚，所有业务表摘要不变；测试后恢复库存 | 截图、cases.json、`test_stock_insufficient_rolls_back` |
| D06 | 真实 SQL 下重复相同订单主键，使用不同明细编号 | 2601/2627；第二次调用不得留下扣库或其他数据，测试外层事务最终回滚 | `test_duplicate_order_id_rolls_back_in_real_sql` |
| F13 | 本人订单 URL 中注入 SQL 片段 | 404；不执行注入、不回显 SQL，状态不变 | 截图、cases.json、注入回归 |
| F14 | 排班开始晚于结束 | 400；显示明确提示，不新增班次 | 截图与请求日志 |
| F15 | 新增加料引用不存在的原料 | 409 `constraint_violation`；无新增记录 | 截图与请求日志 |
| F16 | 测试进程注入数据库连接失败 | 503 友好页面，无私有诊断泄露 | 截图与请求日志；不停止用户 SQL Server |
| 回归 | 0/超限数量、NaN/Infinity、过长姓名、非法手机号、错误主键 | Service/HTTP 拒绝，DAO 未执行或数据库不变 | `test_orders`、`test_maintenance_unit`、`test_handoff_gaps_unit` |
| 回归 | 相同幂等键重复/并发下单，或不同请求体复用键 | 原订单重放，或 409；不二次扣库 | `test_idempotency` |

## 连接失败及错误体验矩阵

| 场景 | 实现方式 | 验收 |
| --- | --- | --- |
| 数据库连接不可用 | F16 仅在测试进程替换 connect，错误携带合成私有文本 | 页面 503，私有文本不出现 |
| 数据库超时 / 事务冲突 | `test_maintenance_failure_is_safe_and_keeps_input`、错误翻译单元测试 | 503，保留输入，不泄露详情 |
| 会话版本失效 | `test_expired_session_redirects_to_login` | 清会话、转登录；测试后恢复版本 |
| 约束冲突 | F15 使用真实 FK 冲突 | 页面友好 409；日志记录错误码而非原始 SQL |
| 未知内部异常 | 统一异常处理及错误翻译测试 | 通用错误信息，不显示堆栈/路径 |

## 证据标准与目录

根目录 `results/phase2/c-acceptance/`：

- `screenshots/编号-角色-功能-pass或rejected.png`：实际浏览器页面截图。
- `database/编号-角色-功能-pass.json`：特定订单快照、库存和积分；全库失败前后仅保存行数与 SHA256 摘要，不导出个人资料。
- `logs/00-all-requests-pass.json`：结构化请求日志白名单，不保存 URL 参数、请求体、Cookie、登录名或密码。
- `logs/01-all-regression-results.json`：测试名、结果、耗时，无原始异常堆栈。
- `logs/02-all-permissions-pass.txt`：26 项数据库权限探针结果；不是实际服务器登录验证。
- `recordings/`：已建立，当前以逐步截图为证据；此阶段不要求录屏，不把空目录声称为已录制。
- `cases.json`：逐用例输入、前置、预期、实际、数据库变化和截图路径。

索引文件不套角色命名；具体截图与业务数据文件遵循角色/功能/结果/编号规则。截图只使用课程演示数据，发布前检查密码、连接信息、本机路径及个人资料。测试不得与其他写库测试并行，以免破坏数据库前后对比。

## 执行顺序

在安装了本机 Edge 的环境中，激活 `db-crs-prj`。Playwright 仅为浏览器验收的可选依赖，不是应用启动依赖：

```powershell
python -m pip install playwright
python tests/c_acceptance.py
python tests/c_regression_report.py
python database/admin/verify_web_permissions.py --database TeabarDB_Phase2_Test --output results/phase2/c-acceptance/logs/02-all-permissions-pass.txt
```

正常流程会在 Test 库保留完成/取消订单及其库存、积分效果；故障注入修改的库存与回归中临时数据会恢复。重复运行前检查原料是否足够，不将库存不足误记为代码回归。第十一部分由用户在新环境执行并填写记录，不由本机结果替代。
