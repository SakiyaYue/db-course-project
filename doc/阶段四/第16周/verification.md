# 第 16 周 · SQL Server 写回与核验

[返回本周首页](README.md) · [预测方法](prediction_analysis.md) · [第 17 周读取规则](handoff.md)

## 1　核对输入

在独立的 TeabarDB_Phase4_Test 生成 12,176 单和 16,748 杯。生成器完成库存与快照检查。完整数据与仓库版本 SHA-256 均为 `9281d1c14732c2ad8557e1cdcac1dd7561e808e11d2ce621bb32f0c47307a9f8`。预测时复查 360 个商品日、关键字段、销量范围、近 30 天杯数、原料覆盖和库存，允许当前库存不同于历史结余。

| 核对项 | 通过条件与实测值 | 依据 |
| --- | --- | --- |
| 营业日与商品 | 4 款各 90 天，日期与商品组合唯一，合计 360 行 | [逐日输入](data/history.csv) |
| 训练与测试 | 前 72 天 13,646 杯，后 18 天 3,102 杯。两段日期无交叠 | [训练集](../第15周/data/train.csv) · [测试集](../第15周/data/test.csv) |
| 零销量 | 两次单品停售都保留，原因与日期可复查 | [影响分析](prediction_analysis.md) |
| 原料统计 | 4 款 × 9 种原料。杯数独立汇总，每款的近 30 天杯数与销量表一致 | [查询](../../../database/phase4/week16/ingredient_usage.sql) · [输入](data/inputs.csv) |

## 2　沿批次 7 追溯一项建议

[运行记录](data/prediction_run.csv) 显示模型为 `LinearRegression-M1`，版本为 `w16-v1/sklearn-1.10.0`，预测日期为 2026-12-27。单个历史文件的摘要用于核对第 15 周数据。成功批次的 `dataset_version` 则由销量和原料两份有序输入共同计算，包含预测时库存。

| 查询对象 | 过滤条件 | 应看到的值 |
| --- | --- | --- |
| [prediction_result](data/prediction_result.csv) | P002、P003 | 珍珠奶茶 94 杯，椰果奶茶 45 杯 |
| [prediction_ingredient_usage](data/prediction_ingredient_usage.csv) | I004 | 两款分别贡献 10,729.20335430 和 5,128.35120643 ml，另两款为 0 |
| [restock_suggestion](data/restock_suggestion.csv) | I004 | 需求 15,857.56 ml，缓冲 6,500 ml，库存 32,050 ml，建议 0 ml |

在 SSMS 选择 `TeabarDB_Phase4_Test`，执行下面的只读查询。复现时请把 7 替换为本机成功批次编号。最后一列是整种原料的建议量，在四行中重复显示，只能读取一次。

```sql
DECLARE @run bigint = 7;
SELECT r.run_id, r.prediction_date, p.product_id, p.planned_qty,
       u.history_amount, u.history_cups, u.usage_qty,
       s.ingredient_id, s.predicted_usage, s.safety_stock,
       s.current_stock, s.suggested_qty
FROM dbo.prediction_run AS r
JOIN dbo.prediction_result AS p ON p.run_id = r.run_id
JOIN dbo.prediction_ingredient_usage AS u
  ON u.run_id = p.run_id AND u.product_id = p.product_id
JOIN dbo.restock_suggestion AS s
  ON s.run_id = u.run_id AND s.ingredient_id = u.ingredient_id
WHERE r.run_id = @run AND r.status = 'SUCCESS' AND u.ingredient_id = 'I004'
ORDER BY p.product_id;
```

## 3　复算九种原料

建议补货量取 `max(0, 预测需求 + 安全库存 − 现存量)`。下表来自[批次 7 的写回结果](data/restock_suggestion.csv)，现存量为预测时快照。不同单位不能相加。

| 原料 | 单位 | 预测需求 | 安全库存 | 现存量 | 建议补货 |
| --- | --- | ---: | ---: | ---: | ---: |
| I001 柠檬 | g | 2,042.31 | 880.36 | 9,850.00 | 0.00 |
| I002 糖浆 | ml | 4,256.30 | 1,777.68 | 15,090.00 | 0.00 |
| I003 红茶汤 | ml | 31,715.11 | 13,000.00 | 64,100.00 | 0.00 |
| I004 牛奶 | ml | 15,857.56 | 6,500.00 | 32,050.00 | 0.00 |
| I005 珍珠 | g | 6,143.34 | 2,654.47 | 12,975.00 | 0.00 |
| I006 芋圆 | g | 947.50 | 385.72 | 2,950.00 | 0.00 |
| I007 冰块 | g | 14,399.54 | 6,047.33 | 49,012.50 | 0.00 |
| I008 椰果 | g | 2,659.76 | 1,010.72 | 7,400.00 | 0.00 |
| I009 茉莉绿茶汤 | ml | 17,065.15 | 7,394.65 | 73,750.00 | 0.00 |

[只读核验脚本](../../../database/phase4/week16/verify_prediction.sql) 检查三个明细表的记录数，按原料汇总商品贡献，复算向上取整后的需求和补货建议，同时列出当前库存供比较。

## 4　重复运行与失败回滚

[实测记录](data/audit.csv) 如下。每次运行均取得新编号。

| 批次 | 结果 | 商品 | 原料 | 换算明细 |
| --- | --- | ---: | ---: | ---: |
| 5 | 成功 | 4 | 9 | 36 |
| 6 | 商品结果插入后注入异常 | 0 | 0 | 0 |
| 7 | 成功 | 4 | 9 | 36 |

两次成功的输入版本一致。失败批次在回滚后记录 TEST 错误。SQL 复算选中 7 并核对汇总需求及建议。测试前后 9 种实际库存一致。内存中仅将牛奶改为 10,000 ml，结果为 15,857.56 + 6,500 − 10,000 = 12,357.56 ml。此模拟没有写入正式建议。把 P001 测试期销量全部替换为 999 后，三个方法对测试首日的预测均保持不变。

按 [README](README.md) 初始化环境后，可在无人同时运行预测的专用实验库复验。[下列测试](../../../database/phase4/week16/verify.py)会新增两次成功和一次故意失败记录。使用新的输出目录。

```powershell
& $p -X utf8 "$src/verify.py" local-results/verify16
```
