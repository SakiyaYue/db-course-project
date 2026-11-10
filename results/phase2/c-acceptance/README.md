# C 第八至第十部分验收结果

日期：2026-11-10。应用基线为提交 `5256f0f`，本轮新增验收脚本和真实重复订单编号测试，未修改应用业务代码。运行环境为 conda `db-crs-prj`、本机 SQL Server、ODBC Driver 18、本机无头 Edge。

## 结论

- 完整回归：**235 passed in 29.63s**，无失败/跳过，逐项记录见 [回归结果](logs/01-all-regression-results.json)。
- 真实浏览器验收：**23 个场景通过**，7 个正常流程节点、16 个失败/拒绝场景，零页面 JavaScript 错误。已生成 23 张截图。
- 数据库权限探针：**26 项通过**，临时探针事务回滚；见 [权限结果](logs/02-all-permissions-pass.txt)。
- 真实重复订单编号测试：第二次调用收到 2601/2627，完整业务状态保持第一次调用后的值；外层事务回滚后恢复测试前状态。
- C 第八、九、十部分已完成。第十一部分的新环境复现由用户另行执行，本机结果不替代新环境验收。

## 正常流程证据

本次会员订单 `O44E732A6B` 包含两条明细（数量 1 和 2），一项加料，合计 19.00。保存 6 条规格选择及各明细消耗快照。库存差额逐项等于消耗快照汇总；完成后会员积分从 **139 增至 158**，重复完成不再增加。

另建排队订单后退款，逐项库存恢复到该次下单之前；再次退款返回 409，无二次返库。详细数据见 [订单与库存积分记录](database/N02-member-order-pass.json) 和 [逐场景记录](cases.json)。

| 节点 | 截图 |
| --- | --- |
| 会员登录与菜单 | [N01](screenshots/N01-member-login-menu-pass.png) |
| 多商品、规格、加料、消耗详情 | [N02](screenshots/N02-member-multiorder-snapshots-pass.png) |
| 店员工作详情 | [N03](screenshots/N03-clerk-work-detail-pass.png) |
| 制作中 / 待取餐 / 完成 | [N04](screenshots/N04-clerk-advance-4-pass.png)、[N05](screenshots/N05-clerk-advance-5-pass.png)、[N06](screenshots/N06-clerk-advance-6-pass.png) |
| 退款成功 | [N07](screenshots/N07-member-refund-pass.png) |

## 失败场景证据

| 场景 | 截图 |
| --- | --- |
| 重复完成 / 退款 | [F01](screenshots/F01-clerk-repeat-complete-rejected.png)、[F02](screenshots/F02-member-repeat-refund-rejected.png) |
| 跨购买者读取 / 退款 | [F03](screenshots/F03-customer-other-order-rejected.png)、[F04](screenshots/F04-customer-other-refund-rejected.png) |
| 顾客访问工作台 / 匿名访问维护中心 | [F05](screenshots/F05-customer-staff-page-rejected.png)、[F06](screenshots/F06-anonymous-protected-page-rejected.png) |
| 店员补库 / 改价 / 读工资 | [F07](screenshots/F07-clerk-stock-write-rejected.png)、[F08](screenshots/F08-clerk-price-write-rejected.png)、[F09](screenshots/F09-clerk-salary-read-rejected.png) |
| 漏选规格 / 非法规格 | [F10](screenshots/F10-customer-missing-spec-rejected.png)、[F11](screenshots/F11-customer-invalid-spec-rejected.png) |
| 库存不足整单回滚 | [F12](screenshots/F12-customer-stock-rollback-rejected.png) |
| SQL 注入编号 | [F13](screenshots/F13-customer-sql-injection-rejected.png) |
| 排班非法时间 / 外键冲突 | [F14](screenshots/F14-manager-invalid-time-rejected.png)、[F15](screenshots/F15-manager-foreign-key-rejected.png) |
| 数据库连接不可用 | [F16](screenshots/F16-anonymous-database-offline-rejected.png) |

会员直接改积分、店长直接改快照等没有合法页面入口的操作，通过真实 SQL 身份探针及参数化 pytest 验证；不伪造不存在的页面按钮。失败前后数据核对采用相关业务表的行数和 SHA256，包含订单、明细、规格、加料、消耗、库存、会员、商品、排班及幂等回执。F16 为测试进程控制的连接故障注入，未关闭真实 SQL Server。

## 日志关联与敏感信息

[cases.json](cases.json) 包含每例前置、输入、预期、实际、数据库断言和截图路径，并通过 `request_ids` 关联[请求日志](logs/00-all-requests-pass.json)。只导出结构化日志白名单；不导出 Cookie、CSRF、登录密码、连接字符串、原始异常或本机账号路径。截图只含课程数据；登录页面显示的是原有公开演示账号，不是真实凭据。

`manifest.json` 为本目录交付物 SHA256 清单（不包含它自身）。[测试计划](../../../docs/phase2/08-testing/C测试计划与证据标准.md)提供五类测试矩阵、用例模板和可复现命令。

## 数据影响与后续

仅连接独立 Test 库。成功完成/退款的订单和正常积分效果保留；故障注入时的库存通过 finally 恢复，重复主键测试和权限探针的临时事务回滚。浏览器、测试服务器和连接在脚本结束时关闭。本轮没有建库或对 Work/源库执行写入。

录屏目录已建立，尚无视频；本阶段使用截图、日志和数据库结果验收。新电脑的建库到启动流程按[新环境交接单](../../../docs/phase2/09-delivery/新环境复现交接单.md)执行并填写自己的结果。第十一部分及以后不因本轮本机验收而自动完成。
