# 第 16 周 · 单店次日销量预测与原料补货建议

[下载第 16 周作业包](第16周作业.zip) · [模型对比与误差分析](prediction_analysis.md) · [SQL Server 核验记录](verification.md) · [第 17 周交接](handoff.md) · [AI 使用记录](ai_log.md)

## 12 月 27 日要准备多少原料？

模拟门店在 2026 年 12 月 26 日收店后，用最近 90 天的已完成订单预测周日销量。四款饮品合计预计销售 **199.34 杯**。每款分别向上取整，按 **201 杯** 备料。现存原料足以覆盖预计消耗和半天安全库存，**九种原料均无需补货**。

| 商品 | 12 月 27 日预测（杯） | 备料（杯） | 前 18 天回测平均绝对误差（杯） |
| --- | ---: | ---: | ---: |
| P001 冰鲜柠檬水 | 35.29 | 36 | 6.93 |
| P002 珍珠奶茶 | 93.80 | 94 | 8.84 |
| P003 椰果奶茶 | 45.00 | 45 | 6.84 |
| P004 茉莉绿茶 | 25.25 | 26 | 5.50 |

[批次 7 的预测原值](data/prediction_result.csv) 保留了更多小数。先将负值截为零，再按原始精度取整。12 月 27 日没有实测值，表中的误差来自 12 月 9 至 26 日的逐日回测。

![各原料的预计消耗、安全库存和可用余量](figures/coverage.png)

**牛奶和红茶汤的库存占用比例最高，均约为 69.8%。** 以牛奶为例，32,050 ml 现存量减去预计消耗 15,857.56 ml，再留出 6,500 ml 安全库存，还有 9,692.44 ml。若现存量降至 10,000 ml，就需要补 12,357.56 ml。后者仅在内存副本中验证，未写入正式批次。[查看九种原料的计算依据](verification.md)

## 从订单到补货建议

| 环节 | 本次结果 | 原始记录 |
| --- | --- | --- |
| 读取 SQL Server | 90 天 × 4 种饮品，合计 16,748 杯。无销售日补零 | [销量输入](data/history.csv) · [第 15 周发布数据](../第15周/data/full_dataset.csv) |
| 比较三种方法 | 训练期内部验证选出 M1。测试 MAE 为 7.03 杯，较上周同期法低 10.9% | [实际值与预测值](data/backtest.csv) · [分商品指标](data/metrics.csv) |
| 换算原料 | 近 30 天的实际单杯用量乘以备料杯数，同种原料合并计算 | [原料输入](data/inputs.csv) · [36 条商品与原料明细](data/prediction_ingredient_usage.csv) |
| 写回数据库 | 批次 7 成功写入 4 条预测和 9 条建议，批次 6 模拟失败后结果全部回滚 | [运行信息](data/prediction_run.csv) · [补货建议](data/restock_suggestion.csv) · [连续运行记录](data/audit.csv) |

第 15 周由组员 A 准备模拟历史。本周由组员 B 负责模型、原料换算、数据库写回和验证。第 17 周将根据最新有效批次执行补货，实际入库和库存变动在该阶段完成。

## 本地复现

在仓库根目录或作业包解压根目录运行。实测 Windows、Python 3.12、SQL Server 默认实例 localhost、ODBC Driver 18 和 Windows 集成身份。使用有权读取实验表、创建预测表和写入结果的账号。首次建库另需本机建库权限。图表使用微软雅黑。压缩包包含第 15 周建库依赖、发布数据和第 16 周程序及记录。

```powershell
python -m venv local-results/week16-env
$p = ".\local-results\week16-env\Scripts\python.exe"
$src = "database/phase4/week16"
& $p -m pip install -r "$src/requirements.txt"
```

已有 TeabarDB_Phase4_Test 和第 15 周数据时跳过建库。仅在缺少此库时执行下一行。生成器会拒绝覆盖已有库，基线脚本由生成器截取，禁止直接执行整个基线脚本。

```powershell
& $p -X utf8 database/phase4/week15/generate_history.py --create --out local-results/history16
```

正常预测只需第一条命令。导出路径须尚不存在，再次运行换新路径或省略 --out。第二条生成四张实验图，首页库存占比图按归档批次单独绘制，第三条只读复查。

```powershell
& $p -X utf8 "$src/train_predict.py" --out local-results/run16
& $p -X utf8 "$src/plot.py" local-results/run16 local-results/fig16
sqlcmd -S localhost -E -C -d TeabarDB_Phase4_Test -f 65001 -b -i "$src/verify_prediction.sql"
```

## 输入与输出

1. [主程序](../../../database/phase4/week16/train_predict.py) 通过 [第 15 周查询](../../../database/phase4/week15/feature_dataset.sql) 读取已完成订单的明细杯数。按商品、日期补零，逐行对照 [发布数据](../第15周/data/full_dataset.csv)。CSV 只用于校验，保留目录结构。这个版本固定用于本次历史批次。
2. [主程序中的 evaluate](../../../database/phase4/week16/train_predict.py) 比较三种方法，forecast 用所选模型重新拟合 90 天历史。用下一天已知的星期日、非节假日和第 91 天作为日历输入。
3. [原料查询](../../../database/phase4/week16/ingredient_usage.sql) 分别汇总杯数和原料快照，避免连接后重复累计。suggest 汇总共享原料，扣除一次库存。
4. [建表脚本](../../../database/phase4/week16/schema.sql) 可重复执行。每次先独立提交 RUNNING，再将三类明细和 SUCCESS 一起提交。异常时回滚并独立记录 FAILED。连接或建表前失败不能写入运行表，进程强制中断时可能留下 RUNNING。导出发生在提交之后。
5. [本次运行](data/prediction_run.csv) 保存模型版本及两个有序输入集的 SHA-256。可查看 [销量](data/history.csv)、[原料输入](data/inputs.csv)、[预测](data/prediction_result.csv)、[换算明细](data/prediction_ingredient_usage.csv) 和 [补货建议](data/restock_suggestion.csv)。时间和编号随运行变化。
