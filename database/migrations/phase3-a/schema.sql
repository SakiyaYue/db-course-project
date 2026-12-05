-- Applied once, in the installation transaction. v1 stock is already a remaining balance.
ALTER TABLE dbo.SalesOrder ADD
    stock_state nvarchar(12) NULL,
    order_reduction decimal(10,2) NOT NULL DEFAULT 0,
    total_discount decimal(10,2) NOT NULL DEFAULT 0;
GO
-- The caller may supply audited exceptions for imported orders in #LegacyStock.
-- Five known seed receipts use the remaining balances recorded in seed_data.sql.
UPDATE o SET stock_state = COALESCE(x.stock_state,
    CASE WHEN o.status=N'已取消' THEN N'已返库' ELSE N'已扣减' END)
FROM dbo.SalesOrder o LEFT JOIN #LegacyStock x ON x.order_id=o.order_id
WHERE x.order_id IS NOT NULL
   OR EXISTS (SELECT 1 FROM teabar_auth.WebOrderRequest r WHERE r.order_id=o.order_id)
   OR (o.order_id IN ('O001','O002','O003','O004','O005') AND CONVERT(date,o.order_time)='20261004');

-- The loader writes demand snapshots and sets inventory directly. An open seed
-- order with no payment receipt can still complete normally or cancel without a return.
UPDATE dbo.SalesOrder SET stock_state=N'待扣减'
WHERE order_id IN ('O004','O005') AND CONVERT(date,order_time)='20261004'
  AND status IN (N'排队中',N'制作中',N'待取餐')
  AND NOT EXISTS(SELECT 1 FROM #LegacyStock x WHERE x.order_id=SalesOrder.order_id)
  AND NOT EXISTS(SELECT 1 FROM teabar_auth.WebOrderRequest r WHERE r.order_id=SalesOrder.order_id);
IF EXISTS (SELECT 1 FROM dbo.SalesOrder WHERE stock_state IS NULL
    OR (status IN (N'排队中',N'制作中',N'待取餐') AND stock_state NOT IN (N'待扣减',N'已扣减'))
    OR (status=N'已取消' AND stock_state NOT IN (N'已返库',N'无需扣减'))
    OR (status=N'已完成' AND stock_state NOT IN (N'已扣减',N'无需扣减')))
    THROW 52900,N'存在来源未确认的旧单，请提供已核对的库存状态映射。',1;
ALTER TABLE dbo.SalesOrder ALTER COLUMN stock_state nvarchar(12) NOT NULL;
ALTER TABLE dbo.SalesOrder ADD DEFAULT N'待扣减' FOR stock_state,
    original_amount AS CONVERT(decimal(12,2),total_amount+total_discount) PERSISTED,
    CHECK(stock_state IN (N'待扣减',N'已扣减',N'已返库',N'无需扣减')),
    CHECK(total_discount>=order_reduction AND order_reduction>=0);
ALTER TABLE dbo.OrderItem ADD
    discount_rate decimal(6,5) NOT NULL DEFAULT 1 CHECK(discount_rate BETWEEN 0 AND 1),
    product_discount decimal(10,2) NOT NULL DEFAULT 0 CHECK(product_discount>=0),
    reduction_share decimal(10,2) NOT NULL DEFAULT 0 CHECK(reduction_share>=0);
GO
ALTER TABLE dbo.OrderItem ADD paid_amount AS
    CONVERT(decimal(10,2),unit_price*quantity-product_discount-reduction_share) PERSISTED;
GO
ALTER TABLE dbo.OrderItem ADD CHECK(paid_amount>=0);

-- Pricing adapter until B supplies the primary-category hierarchy.
CREATE TABLE dbo.ProductDiscountCategory (
    product_id varchar(10) PRIMARY KEY REFERENCES dbo.Product(product_id),
    category_id varchar(10) NOT NULL
);
GO
CREATE VIEW teabar_api.vw_ProductCategoryRate AS
SELECT product_id, CONVERT(decimal(6,5),0.80) AS category_rate FROM dbo.ProductDiscountCategory;
GO
CREATE TABLE dbo.StockAudit (
    audit_id bigint IDENTITY PRIMARY KEY,
    ingredient_id varchar(10) NOT NULL,
    stock_before decimal(10,2) NOT NULL, stock_after decimal(10,2) NOT NULL,
    stock_delta AS CONVERT(decimal(10,2),stock_after-stock_before) PERSISTED,
    changed_at datetime2 NOT NULL DEFAULT SYSDATETIME(),
    operation nvarchar(32) NOT NULL, reference_id varchar(10), employee_id varchar(10),
    actor_login sysname NOT NULL, reason nvarchar(200)
);
GO
-- Shared A/B audit contract. Keep exactly one audit trigger per stock update.
CREATE TRIGGER dbo.tr_Ingredient_StockAudit ON dbo.Ingredient AFTER UPDATE AS
BEGIN
    SET NOCOUNT ON;
    INSERT dbo.StockAudit(ingredient_id,stock_before,stock_after,operation,reference_id,employee_id,actor_login,reason)
    SELECT i.ingredient_id,d.stock,i.stock,
        COALESCE(CONVERT(nvarchar(32),SESSION_CONTEXT(N'stock_operation')),N'直接调整'),
        CONVERT(varchar(10),SESSION_CONTEXT(N'stock_reference')),
        CONVERT(varchar(10),SESSION_CONTEXT(N'stock_employee')),USER_NAME(),
        CONVERT(nvarchar(200),SESSION_CONTEXT(N'stock_reason'))
    FROM inserted i JOIN deleted d ON d.ingredient_id=i.ingredient_id WHERE i.stock<>d.stock;
END;
GO
CREATE VIEW teabar_api.vw_Stock AS
SELECT ingredient_id,ingredient_name,unit,stock,status FROM dbo.Ingredient;
GO
GRANT SELECT ON teabar_api.vw_Stock TO teabar_clerk,teabar_manager;
