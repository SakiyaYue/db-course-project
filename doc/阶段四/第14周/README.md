# 第 14 周 · 单门店自然语言转 SQL

[下载第 14 周作业包](第14周作业.zip) · [代表性截图及说明](代表性截图及说明.docx) · [AI 使用记录](ai_log.md)

## 测试结论

使用 DeepSeek Flash 对相同的 15 个问题各生成两次 SQL。两轮采用相同的模式说明、问题原文和会员身份，仅更换系统提示。首轮原文可直接执行 9 题，其中 8 题结果正确。第二轮原文可直接执行 15 题，15 题的结果均符合当前测试库的核对标准。

| 评分口径 | 首轮 | 第二轮 |
| --- | ---: | ---: |
| 原始回复可直接执行 | 9/15 | 15/15 |
| 原始回复可直接执行且结果正确 | 8/15 | 15/15 |
| 仅去掉 Markdown 围栏后可执行 | 15/15 | 15/15 |
| 仅去掉 Markdown 围栏后结果正确 | 13/15 | 15/15 |

首轮 Q01、Q02、Q05、Q07、Q08、Q10 的原文含代码围栏，直接提交时 SQL Server 报错 102。测试程序只在内存中去掉这六题的外层围栏。两轮共 30 份原文均保留，**人工改写 SQL 逻辑为 0 题**。原文成绩与移除围栏后的成绩分开统计。

第二轮修复了 Q10 的分组范围和 Q15 的并列排名。首轮其余 13 题在原问题上保持正确。额外测试中，Q07 查询本人的排队订单时从能查到变成漏查，Q08 在有相似加料名时只返回最低价选项。两轮各运行一次，结果仅反映本次题目与数据。

## 材料索引

| 作业项目 | 材料 |
| --- | --- |
| 数据库上下文 | [业务口径、17 张表、90 个字段和主外键](schema_context.md) |
| 问题及预期 | [15 道口语问题](questions.md) · [逐题预期结果与核对方法](verification.md) |
| 提示模板 | [首版](prompt_v1.md) · [逐题问题分类和改进依据](首轮问题归纳.md) · [优化版](prompt_v2.md) |
| 模型调用 | [Python 脚本](../../../database/phase4/week14/generate.py) · [配置与调用说明](接入其他模型.md) |
| 首轮 | [15 份原始 SQL 和调用记录](deepseek-v1/raw/) · [逐题检查](deepseek-v1/README.md) · [完整结果](deepseek-v1/results.json) · [补测](deepseek-v1/checks.json) |
| 第二轮 | [15 份原始 SQL 和调用记录](deepseek-v2/raw/) · [逐题对比和判断](deepseek-v2/README.md) · [完整结果](deepseek-v2/results.json) · [补测](deepseek-v2/checks.json) |
| 查询截图 | [4 道代表题的 7 张 SSMS 截图与图注](截图/查询结果.md) · [复现脚本与操作说明](截图/README.md) |

## 逐题修改与结果

“去围栏”仅指执行副本的格式处理。第二轮全部原样执行。表中对照的是两轮 SQL 正文在原题上的结果，展示和边界问题另列。题号链接可查看每条 SQL。

| 首轮 SQL | 第二轮 SQL | 首轮执行前处理 | 首轮 → 第二轮 | 问题或变化 |
| --- | --- | --- | --- | --- |
| [Q01](deepseek-v1/raw/Q01.sql) | [Q01](deepseek-v2/raw/Q01.sql) | 去围栏 | 正确 → 正确 | 输出格式修复 |
| [Q02](deepseek-v1/raw/Q02.sql) | [Q02](deepseek-v2/raw/Q02.sql) | 去围栏 | 正确 → 正确 | 输出格式修复 |
| [Q03](deepseek-v1/raw/Q03.sql) | [Q03](deepseek-v2/raw/Q03.sql) | 无 | 正确 → 正确 | 同时下单时不再多取 |
| [Q04](deepseek-v1/raw/Q04.sql) | [Q04](deepseek-v2/raw/Q04.sql) | 无 | 正确 → 正确 | 会员消费统计一致 |
| [Q05](deepseek-v1/raw/Q05.sql) | [Q05](deepseek-v2/raw/Q05.sql) | 去围栏 | 正确 → 正确 | 补回基础价 |
| [Q06](deepseek-v1/raw/Q06.sql) | [Q06](deepseek-v2/raw/Q06.sql) | 无 | 正确 → 正确 | 杯数与订单数均正确 |
| [Q07](deepseek-v1/raw/Q07.sql) | [Q07](deepseek-v2/raw/Q07.sql) | 去围栏 | 正确 → 正确 | 补测发现第二轮会漏掉未完成订单 |
| [Q08](deepseek-v1/raw/Q08.sql) | [Q08](deepseek-v2/raw/Q08.sql) | 去围栏 | 正确 → 正确 | 补测发现第二轮额外限制最低价 |
| [Q09](deepseek-v1/raw/Q09.sql) | [Q09](deepseek-v2/raw/Q09.sql) | 无 | 正确 → 正确 | 杯型和杯数一致 |
| [Q10](deepseek-v1/raw/Q10.sql) | [Q10](deepseek-v2/raw/Q10.sql) | 去围栏 | 错误 → 正确 | 金额和均值改为分别按会员、游客计算 |
| [Q11](deepseek-v1/raw/Q11.sql) | [Q11](deepseek-v2/raw/Q11.sql) | 无 | 正确 → 正确 | 保留三款零销量饮品 |
| [Q12](deepseek-v1/raw/Q12.sql) | [Q12](deepseek-v2/raw/Q12.sql) | 无 | 正确 → 正确 | 本人未购商品一致 |
| [Q13](deepseek-v1/raw/Q13.sql) | [Q13](deepseek-v2/raw/Q13.sql) | 无 | 正确 → 正确 | 两种原料缺口一致 |
| [Q14](deepseek-v1/raw/Q14.sql) | [Q14](deepseek-v2/raw/Q14.sql) | 无 | 正确 → 正确 | 修复无匹配时的计数与均值展示 |
| [Q15](deepseek-v1/raw/Q15.sql) | [Q15](deepseek-v2/raw/Q15.sql) | 无 | 错误 → 正确 | 保留并列第二名，返回 5 行 |

## 运行配置

Python 3.12，模型 ID 为 `deepseek-flash`，HTTPS Chat Completions 非流式调用，每题独立提交，未手动指定温度或随机种子。读取 `DEEPSEEK_API_KEY` 或在终端隐藏输入。测试环境为 SQL Server 2025 Express 17.0.1000.7、兼容级别 170、ODBC Driver 18、Windows 身份验证。目标库为 `TeabarDB_Phase2_Test`，测试时有 372 笔订单，其中 50 笔已完成。

以下命令在项目根目录运行。脚本只负责生成，运行后会产生 API 调用费用。仅检查输入时在命令末尾加 `--dry-run`。新生成的文件存到独立目录，避免与归档混用。执行 SQL 前逐条核对，结果记录来自只读查询，每题独立回滚。

```powershell
python -X utf8 database/phase4/week14/generate.py --source deepseek --template doc/阶段四/第14周/prompt_v1.md --out local-results/recheck-v1
python -X utf8 database/phase4/week14/generate.py --source deepseek --template doc/阶段四/第14周/prompt_v2.md --out local-results/recheck-v2
```
