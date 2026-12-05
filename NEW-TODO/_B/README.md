# Phase 3 B 交付文档

| 文档 | 内容 |
| --- | --- |
| [B 开发决策](Phase3-B-开发决策.md) | SQL 交付范围与库存操作人追溯。 |
| [B 独立验收与交接](Phase3-B-交接.md) | 触发器、补货事务、窗口查询和递归分类的安装与验收。 |
| [A／B 联测与 C 接手](Phase3-AB-联测.md) | 独立测试库安装、P／Q 联测结果和可重跑的命令。 |
| [B 的 AI 使用记录](Phase3-B-ai_log.md) | 开发、联测与验证过程中的 AI 辅助工作。 |

## 验收证据

- B 独立验收的 [SQL 结果](验收证据/Phase3-B-verification.json) 和 [同一补货单的双会话结果](验收证据/Phase3-B-concurrency.json)。
- A／B 联装后的 [专项 pytest 结果](验收证据/Phase3-AB-sql-pytest.xml) 和 [数据库权限探针结果](验收证据/Phase3-AB-permissions.jsonl)。

阶段任务及共同接口见 [B 待办](../B-待办清单.md)、[A／B 对齐说明](../AB-对齐说明.md) 和 [C 待办](../C-待办清单.md)。
