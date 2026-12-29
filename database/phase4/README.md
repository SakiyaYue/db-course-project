# 数据查询、销量预测与补货

从项目根目录运行。实测 Windows、Conda 环境 `db-crs-prj`、Python 3.15.2、SQL Server 默认实例 localhost、ODBC Driver 18 和 Windows 身份验证。

```powershell
conda activate db-crs-prj
python -m pip install -r requirements.txt -r database/phase4/week16/requirements.txt
```

## 回放已审核的查询

已有 `TeabarDB_Phase3_AB_Test` 时跳过建库。回放读取[两轮原文和提示词](../../doc/阶段四/第14周/README.md)，检查文件摘要，逐题只读执行并回滚。使用新输出文件。结果随库中订单和库存变化，无需模型密钥。

```powershell
python database/admin/prepare_test_database.py --database TeabarDB_Phase3_AB_Test
python database/phase4/week14/replay.py --database TeabarDB_Phase3_AB_Test --out local-results/replay.json
sqlcmd -S localhost -E -C -b -d TeabarDB_Phase3_AB_Test -f 65001 -i database/phase4/week17/check_queries.sql
```

## 生成历史数据并预测

仅在 `TeabarDB_Phase4_Test` 不存在时执行第一条命令。先装载历史订单，再装补货程序和触发器。建库和验收需要相应的数据库管理权限。预测读取数据库内的 90 天销量，并核对[发布数据](../../doc/阶段四/第15周/data/full_dataset.csv)。

```powershell
python database/phase4/week15/generate_history.py --create --out local-results/history
python database/phase4/week17/restock.py install
python database/phase4/week16/train_predict.py --out local-results/forecast
python database/phase4/week17/restock.py preview --day 2026-12-27
```

## 确认补货

店长先查看库存和建议量。将示例中的 27 替换为预览返回的运行编号。默认按建议入库。实际到货有差异时，改用 `--change 原料编号 实际量 原因`，可重复指定多种原料。每个批次只确认一次。

```powershell
python database/phase4/week17/restock.py confirm --run 27
python database/phase4/week17/restock.py trace --run 27
```

确认时重新核对日期、最新完整批次和库存。库存变化后需要重新预测。全部建议为零时仅保存反馈。详情见[预测入库程序](week17/restock_transaction.sql)和[原有入库程序](../phase3/role-b/restock_transaction.sql)。

## 自动验收

在新实验库完成预览后，可直接运行以下脚本来代替手工确认。它会模拟盘点并实际提交补货，检查无需求、差异、并发、重复确认和失败回滚。重复实验使用 `--repeat` 和新的输出文件，脚本会重新模拟初始库存并保留已有单据。

```powershell
python database/phase4/week17/verify.py --out local-results/receipt.json
```
