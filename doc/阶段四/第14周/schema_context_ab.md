# 第 14 周数据库上下文补充 · 阶段三 A/B 联测库

仅在查询目标切换到 `TeabarDB_Phase3_AB_Test` 时使用。本机没有该库，本页依据仓库中的[结构脚本](../../../database/phase3/role-b/schema.sql)、[联测迁移](../../../database/phase3/role-b/ab_compatibility.sql)和[库存触发器](../../../database/phase3/role-b/trigger.sql)整理。切换前核对目标实例的版本、兼容级别和样例数据。

沿用[主上下文](schema_context.md)的记号和销售口径。使用时替换主上下文的环境说明和临时优惠映射段，并补入以下内容。当前商品分类只走 `Product.category_id`，临时优惠映射仅保留作迁移来源。内部审计上下文表和登录身份信息不参与业务查询。

## dbo.Product 新增字段

```text
category_id varchar(10)?  商品当前主分类，空值表示未分类
FK (category_id) -> ProductCategory(category_id)
```

## dbo.ProductCategory · 商品分类树

```text
category_id varchar(10)       分类编号，字母、数字、下划线或连字符
category_name nvarchar(50)    分类名，非空白
parent_id varchar(10)?        直接父分类，根节点为 NULL
discount_rate decimal(6,5)?   当前分类折后比例，大于 0 且不超过 1，NULL 表示无分类优惠
PK (category_id)
FK (parent_id) -> ProductCategory(category_id)
```

按父子关系查后代时，用子节点的 parent_id 连接父节点的 category_id。分类优惠取商品直接所属分类，不能推断历史订单的分类或折扣。联测样例中 B3TR → B3TC → B3TG 依次为根、子、孙分类。

## dbo.RestockOrder · 每张补货单一行

```text
restock_id varchar(10)     补货单号，如 B3TRST
status nvarchar(12)        待入库、已入库
received_at datetime2(0)?  实际入库时间，待入库时为空，已入库时必填
PK (restock_id)
```

## dbo.RestockItem · 每张补货单每种原料一行

```text
restock_id varchar(10)     所属补货单号
ingredient_id varchar(10)  补入原料编号
quantity decimal(10,2)     补货数量 > 0，单位取自 Ingredient.unit
PK (restock_id, ingredient_id)
FK (restock_id) -> RestockOrder(restock_id)
FK (ingredient_id) -> Ingredient(ingredient_id)
```

统计已入库量时限定 `RestockOrder.status = N'已入库'`，按 received_at 归日。核对库存流水时限定 `StockAudit.operation = N'补货入库'`，同时匹配 reference_id 与 restock_id、两侧的 ingredient_id。不要把流水和单据的数量相加。

## dbo.StockAudit 操作类型

完整联测库的新订单完成流水使用“订单扣减”，旧流水可能使用“订单完成”。其他操作示例有订单退款、补货入库、库存调整、库存变更、原料初始化和原料移除。仅凭正的 stock_delta 无法判断是否为补货单入库。
