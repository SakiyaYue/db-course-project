# 第 14 周数据库上下文 · 蜜雪冰城单门店

目标库 `TeabarDB_Phase2_Test` 已安装阶段三 A 的计价与库存扩展。实测环境为 SQL Server 2025 Express 17.0.1000.7，兼容级别 170。使用 T-SQL 和 `dbo.表名`，中文常量加 `N` 前缀。只生成只读查询，只使用下列 17 张业务表和所列字段。未提供的数据应说明缺失。

## 查询口径

| 问题 | 统计方法 |
| --- | --- |
| 销售额、销量、客单价 | 默认只取 `SalesOrder.status = N'已完成'`。查订单状态分布、取消率、排队情况时按题意保留相应状态。库存状态不能代替订单状态。 |
| 时间范围 | 按门店下单时间 `order_time` 归日，没有完成时间列。起止日均包含时用 `order_time >= @start_date AND order_time < DATEADD(day, 1, @end_date)`，两个参数均为 date。 |
| 整店或会员消费 | 每单一行时用 `SUM(total_amount)`、`COUNT(*)`、`AVG(total_amount)`。连到明细后按 `COUNT(DISTINCT o.order_id)` 计单。先还原每单一行再算客单价，不能用 DISTINCT 金额去重。 |
| 按商品统计 | 按 `product_id` 分组，销量用 `SUM(quantity)`，实收用 `SUM(paid_amount)`，优惠前金额用 `SUM(sub_amount)`。同一单可能包含多种商品。保留零销量时，从商品表左连已筛选并聚合的销量。 |
| 历史价格与名称 | 以成交快照为准。当前商品名可通过商品编号关联。历史订单可能早于折扣规则，不按当前价格或会员身份重算。 |
| 规格、加料、原料 | 三者均可一对多关联明细。仅筛选时优先用 EXISTS，需同时统计时各自先按 `item_id` 聚合，避免重复累计杯数和金额。 |
| 原料消耗与库存 | 已完成订单的原料用量按原料汇总 `OrderItemIngredient.amount`，已含杯数和加料。查实际库存变动用 `StockAudit`，查当前余量用 `Ingredient.stock`。按原料及单位分别统计。 |
| 会员与游客 | `member_id IS NOT NULL` 表示会员，`member_id IS NULL` 表示游客。保留游客时用 LEFT JOIN。只按编号或汇总结果展示，避免输出姓名、电话、游客标识和审计自由文本。 |

## 字段与关系

下列字段默认非空，`?` 表示目录允许 NULL，`计算` 表示数据库计算列。PK 为主键，UQ 为唯一键，FK 从子表指向父表，多列键按列序同时匹配。金额单位为元，数量单位见各表。示例只说明取值，不限定查询范围。

### dbo.SalesOrder · 每单一行

```text
order_id varchar(10)           订单号，如 O001
member_id varchar(10)?         会员编号，与 guest_id 恰有一个非空
order_time datetime2(0)        下单时间，如 2026-10-04 10:00:00
total_amount decimal(10,2)     整单实付 ≥ 0，等于该单明细 paid_amount 之和
status nvarchar(20)            排队中、制作中、待取餐、已完成、已取消
guest_id uniqueidentifier?     游客标识，无游客主表
stock_state nvarchar(12)       待扣减、已扣减、已返库、无需扣减
order_reduction decimal(10,2)  整单满减 ≥ 0，已分摊到明细
total_discount decimal(10,2)   商品优惠与满减合计 ≥ order_reduction
original_amount decimal(12,2)? 计算，total_amount + total_discount
PK (order_id)
FK (member_id) -> Member(member_id)
```

### dbo.OrderItem · 一行是一种商品及其选配组合，可含多杯

```text
item_id varchar(10)                  明细编号，如 T001
order_id varchar(10)                 所属订单号
product_id varchar(10)               商品编号
product_name_snapshot nvarchar(50)   下单时商品名，如珍珠奶茶
quantity int                         杯数，正整数
base_price_snapshot decimal(10,2)    下单时单杯基础价 ≥ 0
unit_price decimal(10,2)             优惠前单杯价 ≥ 0，已含规格差价及加料价
sub_amount decimal(10,2)             计算，unit_price × quantity
discount_rate decimal(6,5)           商品折后比例，0 至 1，0.90 表示九折
product_discount decimal(10,2)       本行商品优惠额 ≥ 0
reduction_share decimal(10,2)        本行分到的整单满减额 ≥ 0
paid_amount decimal(10,2)?           计算，sub_amount − product_discount − reduction_share，非负
PK (item_id)
FK (order_id) -> SalesOrder(order_id)
FK (product_id) -> Product(product_id)
```

### dbo.Member · 会员当前资料

```text
member_id varchar(10)   会员编号
name nvarchar(50)       会员姓名，不能用来唯一识别会员
phone varchar(20)       1 开头的 11 位数字，仅说明结构
points int              当前积分 ≥ 0，无积分变动明细
PK (member_id)
UQ (phone)
```

### dbo.Product · 当前商品

```text
product_id varchar(10)      商品编号，如 P001
product_name nvarchar(50)   商品名，如冰鲜柠檬水，允许重名
base_price decimal(10,2)    当前基础价 ≥ 0，如 6.00
status nvarchar(10)         在售、下架
description nvarchar(200)?  商品描述
PK (product_id)
```

### dbo.ProductDiscountCategory · 阶段三 A 的临时优惠映射

```text
product_id varchar(10)   每件商品至多一条优惠映射
category_id varchar(10)  优惠分类编号，本库无分类名称、父分类或分类外键
PK (product_id)
FK (product_id) -> Product(product_id)
```

本机核对时此表为空。A 版计价对有映射的商品按八折处理，会员九折与分类折扣取更优惠者，折后合计满 35 元减 5 元。分析历史优惠直接读明细金额。

### dbo.Specification · 规格选项

```text
spec_id varchar(10)      规格编号，如 S002
spec_type nvarchar(20)   糖度、温度、杯型
spec_name nvarchar(20)   规格名，如五分糖、少冰、大杯
PK (spec_id)
UQ (spec_type, spec_name)
UQ (spec_id, spec_type)
```

### dbo.ProductSpecification · 每种商品可配置的规格

```text
product_id varchar(10)     商品编号
spec_id varchar(10)        规格编号
price_delta decimal(10,2)  当前每杯差价，可为负、零或正
status nvarchar(10)        可用、停用
PK (product_id, spec_id)
FK (product_id) -> Product(product_id)
FK (spec_id) -> Specification(spec_id)
```

### dbo.ItemSpec · 明细所选规格快照

```text
item_id varchar(10)                 明细编号
spec_type nvarchar(20)              每条明细每类规格至多一项
spec_id varchar(10)                 所选规格编号
spec_name_snapshot nvarchar(20)     下单时规格名
price_delta_snapshot decimal(10,2)  下单时每杯差价，可负
PK (item_id, spec_type)
FK (item_id) -> OrderItem(item_id)
FK (spec_id, spec_type) -> Specification(spec_id, spec_type)
```

### dbo.AddOn · 当前加料

```text
addon_id varchar(10)        加料编号，如 A001
addon_name nvarchar(50)     加料名，如加芋圆
price decimal(10,2)         每杯加料价 ≥ 0
ingredient_id varchar(10)   对应原料编号
extra_amount decimal(10,2)  每杯额外用量 > 0，单位取自原料
status nvarchar(10)         可用、缺货
PK (addon_id)
UQ (addon_name)
FK (ingredient_id) -> Ingredient(ingredient_id)
```

### dbo.ItemAddOn · 明细所选加料快照

```text
item_id varchar(10)                 明细编号
addon_id varchar(10)                加料编号，同一明细同种加料至多一行
addon_name_snapshot nvarchar(50)    下单时加料名
price_snapshot decimal(10,2)        下单时每杯加料价 ≥ 0
PK (item_id, addon_id)
FK (item_id) -> OrderItem(item_id)
FK (addon_id) -> AddOn(addon_id)
```

### dbo.Ingredient · 单店原料与当前库存

```text
ingredient_id varchar(10)       原料编号，如 I006
ingredient_name nvarchar(50)    原料名，如芋圆
unit nvarchar(10)               g、ml、个
stock decimal(10,2)             当前账面余量 ≥ 0，单位为个时取整数
status nvarchar(10)             可用、缺货，独立于库存数值，零库存也可能标记可用
PK (ingredient_id)
```

### dbo.Recipe · 每杯基础配方

```text
product_id varchar(10)     商品编号
ingredient_id varchar(10)  原料编号
base_amount decimal(10,2)  每杯基础用量 > 0，未含规格调整及加料
PK (product_id, ingredient_id)
FK (product_id) -> Product(product_id)
FK (ingredient_id) -> Ingredient(ingredient_id)
```

### dbo.SpecificationIngredient · 规格对配方用量的影响

```text
product_id varchar(10)     商品编号
spec_id varchar(10)        规格编号
ingredient_id varchar(10)  受影响的配方原料
factor decimal(5,2)        倍率 ≥ 0，缺记录按 1；多种已选规格的倍率相乘
PK (product_id, spec_id, ingredient_id)
FK (product_id, spec_id) -> ProductSpecification(product_id, spec_id)
FK (ingredient_id) -> Ingredient(ingredient_id)
FK (product_id, ingredient_id) -> Recipe(product_id, ingredient_id)
```

### dbo.OrderItemIngredient · 每条明细的原料需求快照

```text
item_id varchar(10)        明细编号
ingredient_id varchar(10)  原料编号
amount decimal(10,2)       整行该原料总用量 > 0，按原料单位计，不能再乘 quantity
PK (item_id, ingredient_id)
FK (item_id) -> OrderItem(item_id)
FK (ingredient_id) -> Ingredient(ingredient_id)
```

### dbo.StockAudit · 每条流水对应一种原料的一次库存变化

```text
audit_id bigint              自增流水号，时间相同时可用于排序
ingredient_id varchar(10)    原料编号
stock_before decimal(10,2)   变动前余量
stock_after decimal(10,2)    变动后余量
stock_delta decimal(10,2)?   计算，stock_after − stock_before，正数增加，负数减少
changed_at datetime2(7)      库存变动时间
operation nvarchar(32)       操作类型，如订单完成、订单退款、补库、调整、盘点、直接调整
reference_id varchar(10)?    关联业务单号，含义取决于操作类型
employee_id varchar(10)?     操作员工编号，可能没有记录
actor_login sysname          审计主体，仅说明结构，不读取或输出
reason nvarchar(200)?        操作原因
PK (audit_id)
```

本表没有声明外键。按同名编号左连 Ingredient 或 Employee 可保留历史流水。订单完成、订单退款的 `reference_id` 可按 `SalesOrder.order_id` 核对。一次订单可能产生多条原料流水。

### dbo.Employee · 员工当前资料

```text
employee_id varchar(10)  员工编号
name nvarchar(50)        员工姓名
status nvarchar(10)      在职、离职
salary decimal(10,2)     月薪 ≥ 0
role nvarchar(20)        店员、店长
PK (employee_id)
```

### dbo.DutyRoster · 员工值班区间

```text
duty_id varchar(10)      排班编号
employee_id varchar(10)  值班员工编号
start_time datetime2(0)  开始时间
end_time datetime2(0)    结束时间，晚于开始时间
PK (duty_id)
UQ (employee_id, start_time)
FK (employee_id) -> Employee(employee_id)
```

订单没有经办员工字段。排班只能说明某时段谁在值班，不能确认谁处理了某笔订单。

## 可手算的业务样例

- 2026-10-04 的 O001 有两行。T001 是 2 杯珍珠奶茶，每杯基础价 8 元，大杯加 2 元，加芋圆 1 元，行实付 22 元。T002 是 1 杯冰鲜柠檬水，实付 6 元。整单计 1 单、3 杯、28 元。
- T001 有大杯、五分糖、少冰三条规格记录。芋圆 I006 每杯加 50 g，需求快照已记 100 g。直接连接三条规格再汇总会把用量放大三倍。
- 同日 O002、O003 各实付 9 元，均已完成。O004 制作中，O005 排队中。当日已完成共 3 单、5 杯、46 元，两笔同金额订单都应计入。
