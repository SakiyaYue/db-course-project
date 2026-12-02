# 数据库模式与 ER 图

本文描述 v0.1 到 v1.0 的 17 表迁移阶段。Web 初始化在此基础上增加幂等回执表和读取扩展。见[迁移与恢复说明](迁移与恢复.md)。

## 1. 目标关系模式

### 1.1 保留现有 16 表

完整关系属性、字段类型和约束见 [v1.0 数据字典](数据字典.md)。下表列出迁移保留的关系。

| 分组 | 保留的关系 | 处理理由 |
| --- | --- | --- |
| 交易 | `SalesOrder`、`OrderItem`、`ItemSpec`、`ItemAddOn`、`OrderItemIngredient` | 保留归属、金额、名称/价格/消耗快照和历史标识 |
| 商品配置 | `Product`、`Specification`、`ProductSpecification`、`Recipe`、`SpecificationIngredient`、`AddOn` | 保留当前商品、规格、配方和加料的独立事实与关联码 |
| 资源与人员 | `Ingredient`、`Member`、`Employee`、`DutyRoster` | 保留单门店库存、积分、业务岗位和多人值班 |
| 身份 | `teabar_auth.PrincipalBinding` | 保留当前数据库 SID 到购买身份的映射；会员编号不增加唯一约束 |

`OrderItem.sub_amount` 继续使用现有持久化计算列；包含该列的关系存在已解释的 3NF 例外。`ItemSpec` 保留 3NF、非 BCNF 结构，以主码和复合 FK 直接保证规格类型规则。

### 1.2 新增 `teabar_auth.WebAccount`

字段、类型和约束见[数据字典](数据字典.md)。

候选码为 `account_id`、`login_name`、`principal_sid`，各自决定其余属性；没有其他非码决定因素，按当前业务规则满足 BCNF。`app_role` 表示此账号应当拥有的角色，不能反推唯一账号。角色与数据库角色成员关系之间的一致性属于跨对象安全规则，由管理员初始化与认证上下文接口共同检查。

每账号映射一个独立 `web_* WITHOUT LOGIN` 数据库用户，SID 在账号表唯一；不重复保存数据库用户名，也不在本表重复保存 `member_id`、`guest_id`。数据库用户名称按 SID 从系统目录解析；购买者再经现有 `PrincipalBinding` 解析归属。店员、店长没有购买身份绑定也可拥有账号。

SID 不对 `PrincipalBinding` 建 FK，因为那会错误要求工作账号也必须具有购买身份；也不对 SQL Server 系统目录建立用户表 FK。管理员和上下文接口必须检查 SID 对应唯一、有效的指定数据库用户。重建用户后不自动继承旧账号绑定；先禁用账号、核对身份和授权，再更新映射、递增会话版本并记录操作。

`session_version` 用于停用、重置密码、改角色或改 SID 后使旧会话失效。会话只保存 `account_id` 和登录时版本等必要信息；每次业务请求重新解析有效上下文，版本不一致即要求重新登录。

## 2. 对象变更对照

| 类别 | 对象 | 动作 | 数据/接口影响 |
| --- | --- | --- | --- |
| 业务表 | 15 张 `dbo` 业务表 | 保留全部列和键 | 232 行基准业务样例及快照不重写 |
| 绑定表 | `teabar_auth.PrincipalBinding` | 保留结构 | 原 demo 绑定不改；管理员可新增 Web 购买者绑定 |
| 账号表 | `teabar_auth.WebAccount` | 新增 | 7 列、3 个候选码；存哈希，不存明文密码 |
| 核心下单 | `teabar_api.usp_PlacePaidOrder` | 升级过程体 | 原参数与成功返回列不变；逐明细正消耗检查在扣库前执行 |
| JSON 下单 | `teabar_api.usp_PlacePaidOrderJson` | 新增 | 宽参数接收、严格校验、转 TVP 后调用原核心过程 |
| 认证查询 | `teabar_auth.usp_GetWebCredential` | 新增 | 仅受限应用入口可读单账号认证材料 |
| 会话上下文 | `teabar_auth.usp_GetWebContext` | 新增 | 按账号及会话版本返回经过核验的角色和数据库用户映射 |
| 原接口 | 其余 14 个过程、16 个 API 视图、1 个身份函数、3 个 TVP | 保留 | 参数、本人过滤和结果列沿用冻结接口 |
| 正式视图 | 13 个 `dbo` 视图 | 保留 | 用于基线回归与报告；不全部授权给应用入口 |
| 索引 | 下列 3 个非聚集索引 | 新增 | 改善本人订单与明细读取，不改变查询语义 |
| 用户和授权 | `web_*`、`teabar_web_app` | 管理员初始化 | 与结构迁移分开；不在源码写连接密码 |

迁移新增以下索引。

| 名称 | 键列 | INCLUDE / 过滤 | 依据 |
| --- | --- | --- | --- |
| `IX_SalesOrder_Member_Time` | `(member_id, order_time)` | `total_amount, status`；`member_id IS NOT NULL` | 会员本人订单列表 |
| `IX_SalesOrder_Guest_Time` | `(guest_id, order_time)` | `total_amount, status`；`guest_id IS NOT NULL` | 游客购买账号本人订单列表 |
| `IX_OrderItem_Order` | `(order_id)` | `product_id, quantity, unit_price, sub_amount, product_name_snapshot, base_price_snapshot` | 订单到明细连接；父 FK 子侧索引 |

这些索引属于明确查询路径的设计，未进行执行计划或性能实测，不声称已证明加速。保留原聚集 PK；其键会包含在非聚集索引中。迁移前核查同名索引及其定义，不覆盖含义不同的现有对象。不额外增加推测性索引。

## 3. 安全对象与初始化边界

### 3.1 目标角色与用户

保留四个业务角色及六个 `demo_*` 用户。初始化创建六个业务演示用户：`web_guest_a`、`web_guest_b`、`web_member_a`、`web_member_b`、`web_clerk`、`web_manager`，分别属于唯一对应的业务角色；全部使用 `WITHOUT LOGIN`，由后端在数据库连接内进行身份切换。

新增受限应用入口用户 `teabar_web_app`，映射部署时提供的连接身份。连接可由受限 SQL Login 或受限 Windows 身份提供，具体凭据与登录对象由管理员配置；禁止把开发者管理员连接当最终运行身份。入口不是上述业务角色成员。

| 入口/主体 | 明确授予 | 不授予 |
| --- | --- | --- |
| `teabar_web_app` | 两个认证过程 EXECUTE；三个公开菜单视图 SELECT；逐个 `web_*` 的 IMPERSONATE | 业务基表写入、账号/绑定表直接读写、demo/任意用户切换、用户/角色管理、db_owner |
| `web_guest_*` | `teabar_customer` 原能力及 JSON 过程 EXECUTE | 切换身份、读取认证哈希、其他人的订单 |
| `web_member_*` | `teabar_member` 原能力及 JSON 过程 EXECUTE | 任意改积分、读取其他会员数据 |
| `web_clerk` / `web_manager` | 对应原角色能力 | 认证材料、切换身份、直接修改历史快照或核心业务表 |

公开视图为 `teabar_api.vw_Menu`、`vw_AvailableSpecifications`、`vw_AvailableAddOns`。未登录请求停留在应用入口身份，只读这三项。浏览器从不直接持有数据库凭据或认证查询结果。

认证过程由 dbo 所有的 `teabar_auth` 架构提供受控静态查询，调用上下文仍为调用者；不对业务用户开放认证过程，不使用 `WITH EXECUTE AS OWNER` 执行业务下单。四类角色对账号表不授 SELECT/DML。

### 3.2 账号初始化

管理员初始化按顺序创建业务用户和角色授权、购买者绑定、WebAccount。应用通过登录凭据和会话上下文检查建立业务身份，调用规则、返回值和错误码见[数据库接口](数据库接口.md)。

## 4. 无损连接、依赖保持与保留理由

### 4.1 关系与关联

现有表均不进行关系分解或合并，旧列、PK/UK/FK 和成交快照保持，原关系可原样读取，因而不存在因拆合表产生的连接伪元组或依赖丢失。新增 WebAccount 记录新的账号事实，不把既有会员或员工主档迁入账号表。

账号经唯一 SID 对应数据库用户；购买者再经 PrincipalBinding 主码取得最多一个绑定。工作账号的绑定为可选关系，应使用受控分支或外连接，不可用内连接把无绑定的店员/店长账号丢弃。这个可选关联不是所有账号都必须匹配的 FK。

### 4.2 未采用的 BCNF 分解

`ItemSpec` 以 `spec_id → spec_type` 分成类型映射和选择快照时，交集 `spec_id` 决定类型映射，分解无损；但是“一明细一类型”不再能由单表 PK 直接保证，关键依赖不保持。现目标保留 3NF 原结构及复合外键。

`OrderItem` 排除派生小计后保留全部基础事实，可用同一乘法公式重建小计，不丢失可独立维护的业务事实。当前选择仍保留计算列来统一金额表达，不增加乘法结果业务表；明确保留完整关系的范式例外。

## 5. 迁移前后的对象数量

| 对象 | 完整 v0.1 | 结构迁移后目标 |
| --- | --- | --- |
| 物理表 / 字段 | 16 / 74 | 17 / 81 |
| 主码 / 额外 UNIQUE | 16 / 6 | 17 / 8 |
| 外键 | 19 | 19，不对系统目录伪造 FK |
| API / dbo 视图 | 16 / 13 | 16 / 13 |
| API / auth 过程 | 15 / 0 | 16 / 2，总计 18 |
| 身份函数 / TVP / 业务角色 | 1 / 3 / 4 | 1 / 3 / 4 |
| 新增普通非聚集索引 | 0 | 3；不含 PK/UK 自动索引 |

上述数字为预期设计，不是当前库采集值。结构迁移后 WebAccount 可以为空；管理员初始化后演示账号为 6 条，新增 4 条购买者绑定，原绑定与 232 行业务样例保持。用户/登录配置单独验收，不用这些演示新增行混淆业务基准行数。

## 6. ER 图

| 图 | 可编辑源 | PNG |
| --- | --- | --- |
| 总图：17 表、81 字段、19 FK | [Mermaid](../../design/er/v1.0/ER图_v1.0.mmd)、[DOT](../../design/er/v1.0/ER图_v1.0.dot) | [总图](../../design/er/v1.0/ER图_v1.0.png) |
| 交易与历史快照 | [DOT](../../design/er/v1.0/ER图_v1.0_交易.dot) | [交易图](../../design/er/v1.0/ER图_v1.0_交易.png) |
| 商品、规格、配方和原料 | [DOT](../../design/er/v1.0/ER图_v1.0_配置.dot) | [配置图](../../design/er/v1.0/ER图_v1.0_配置.png) |
| 账号、购买身份、会员及人员 | [DOT](../../design/er/v1.0/ER图_v1.0_身份与人员.dot) | [身份与人员图](../../design/er/v1.0/ER图_v1.0_身份与人员.png) |

深色表是保留对象，蓝色 WebAccount 是新增目标。实线表示 FK，对应完整安装后的19条约束；虚线表示SID匹配、订单归属或值班时间匹配，不能当成物理FK。图中 `?` 表示可空；PK/UK是键标记，复合键按表说明整体理解；`CK-derived` 是推导候选码，不表示 SQL CHECK。

`1..N` 的订单明细与原料消耗下限是目标业务规则，依赖下单过程和迁移预检，不由 FK 自动保证；迁移安装逐明细正消耗校验。ItemSpec图中 `0..3` 表达存储结构允许的选择数，真实成交须为商品配置的每种类型选择恰好一个，至少一类、至多三类，由过程检查。加料选择可为空。

WebAccount 与 PrincipalBinding 的 SID 关联双方至多一个，购买者必须有活动绑定，工作账号不要求绑定；无 FK。与实际数据库用户的 SID 对应由安全对象初始化和上下文过程核验，系统目录不作为新增业务表计数。

订单-值班按 `start_time <= order_time < end_time` 匹配，可同时对应多人；订单与绑定通过购买身份匹配，不保证一订单只有一个 principal，因为现有会员可有多绑定。

### 重建与检查

[build-design.py](../../design/er/v1.0/build-design.py) 从冻结建表SQL提取基础列，再补入 `guest_id`、PrincipalBinding 和目标 WebAccount；统一生成目标字典、Mermaid及四份DOT源。它不会连接数据库。命令从仓库根目录执行：

```powershell
python design/er/v1.0/build-design.py
node design/er/v1.0/render-er.cjs <bundled-node-modules-directory>
```

[render-er.cjs](../../design/er/v1.0/render-er.cjs) 使用桌面运行时附带的 `@viz-js/viz` 与 `sharp` 将同源DOT渲染为PNG；运行时目录从桌面依赖工具取得，不将个人绝对路径写进项目。修改模型时同步更新构建源、字典和所有导出，避免只改图片。
