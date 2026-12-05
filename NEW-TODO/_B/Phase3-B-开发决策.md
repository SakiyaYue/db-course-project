# Phase 3 组员 B 开发决策

## 交付入口

B 按仓库待办交付 SQL Server 脚本、测试数据、验收证据及交接说明。四个主要文件为 `trigger.sql`、`restock_transaction.sql`、`window_query.sql` 和 `recursive_query.sql`。补货以人工填写的 SQL 明细为输入。A 的现有页面作为联测中的兼容性验证入口。 [B 待办](../B-待办清单.md) · [B SQL 交接](Phase3-B-交接.md)

## 操作人追溯

库存流水记录数据库调用者。有可信员工身份时校验并记录员工编号，其余情况允许为空。A 负责其订单、退款和库存调整入口的审计来源，B 负责补货入口、审计对象和库存流水。 [A／B 对齐说明](../AB-对齐说明.md) · [联测接口](Phase3-AB-联测.md)
