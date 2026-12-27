# 第 17 周交接 · 从预测批次生成补货单

[返回第 16 周首页](README.md) · [批次 7 的核验示例](verification.md)

## 怎样选择批次

以 [查询脚本](../../../database/phase4/week16/verify_prediction.sql) 为起点。业务日为 2026-12-27。先筛选 SUCCESS、目标日匹配且拥有 4 个商品、9 种原料、36 条对应关系的批次，再按 finished_at 和 run_id 降序取首条。没有有效批次时停止。运行编号由本机生成，不要硬编码 7。

## 如何关联商品与原料

- prediction_result 以 run_id、product_id 为键。planned_qty 是备料杯数。
- prediction_ingredient_usage 以 run_id、product_id、ingredient_id 为键。usage_qty 是该商品贡献的原料用量，零值也保留。history_amount / history_cups 可还原单杯消耗。
- restock_suggestion 以 run_id、ingredient_id 为键。predicted_usage 和 safety_stock 的单位来自 Ingredient.unit。current_stock 为快照，suggested_qty 为原始建议。通过换算表关联商品，避免将共享原料重复入库。

## 入库前需要复查什么

第 16 周只写预测表。第 17 周需在事务内锁定和复查现存量，保留原建议、实际量与差异原因，并防止同批重复入库。零建议不要传给只接受正数的入库过程。演示正数补货时使用隔离测试副本，将 I004 现存设为 10000 ml 后重新预测。第 15 周生成器初始化的是独立库，接入前需确认第三阶段表类型、权限、审计和事务对象已迁移。
