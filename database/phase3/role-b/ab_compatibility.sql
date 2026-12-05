-- Apply after A's formal migration and B's objects, inside the integration transaction.
IF COL_LENGTH(N'dbo.OrderItem', N'paid_amount') IS NULL OR OBJECT_ID(N'dbo.ProductDiscountCategory', N'U') IS NULL
    THROW 52950, N'请先安装 A 的正式结构和计价对象。', 1;

IF COL_LENGTH(N'dbo.ProductCategory', N'discount_rate') IS NULL
    ALTER TABLE dbo.ProductCategory ADD discount_rate DECIMAL(6,5) NULL
        CONSTRAINT CK_ProductCategory_DiscountRate CHECK (discount_rate > 0 AND discount_rate <= 1);
GO
-- Transfer A's explicit promotional categories once. Null still means no category offer.
IF NOT EXISTS (SELECT 1 FROM sys.extended_properties WHERE class = 0 AND name = N'TeabarDB.Phase3AB.Installed')
BEGIN
    IF EXISTS (
        SELECT 1 FROM dbo.ProductDiscountCategory AS legacy
        JOIN dbo.Product AS p ON p.product_id = legacy.product_id
        WHERE p.category_id IS NOT NULL AND p.category_id <> legacy.category_id
    ) OR EXISTS (
        SELECT 1 FROM dbo.ProductDiscountCategory AS legacy
        JOIN dbo.ProductCategory AS c ON c.category_id = legacy.category_id
        WHERE c.discount_rate IS NOT NULL AND c.discount_rate <> 0.80
    )
        THROW 52950, N'临时折扣记录与正式主分类冲突，需先明确分类与折扣。', 1;

    INSERT dbo.ProductCategory(category_id, category_name, discount_rate)
    SELECT DISTINCT legacy.category_id, N'优惠分类 ' + legacy.category_id, 0.80
    FROM dbo.ProductDiscountCategory AS legacy
    WHERE NOT EXISTS (SELECT 1 FROM dbo.ProductCategory AS c WHERE c.category_id = legacy.category_id);

    UPDATE c SET discount_rate = 0.80
    FROM dbo.ProductCategory AS c
    WHERE c.discount_rate IS NULL
      AND EXISTS (SELECT 1 FROM dbo.ProductDiscountCategory AS legacy WHERE legacy.category_id = c.category_id);

    UPDATE p SET category_id = legacy.category_id
    FROM dbo.Product AS p JOIN dbo.ProductDiscountCategory AS legacy ON legacy.product_id = p.product_id
    WHERE p.category_id IS NULL;
END;
GO
CREATE OR ALTER VIEW teabar_api.vw_ProductCategoryRate
AS
SELECT p.product_id, c.discount_rate AS category_rate
FROM dbo.Product AS p JOIN dbo.ProductCategory AS c ON c.category_id = p.category_id
WHERE c.discount_rate IS NOT NULL;
GO
-- A's standalone trigger is provisional. B records both the actor and the original login.
DROP TRIGGER IF EXISTS dbo.tr_Ingredient_StockAudit;
GO
CREATE OR ALTER VIEW teabar_api.vw_RestockHistory
AS
SELECT a.audit_id, a.changed_at, a.ingredient_id, i.ingredient_name, i.unit,
       a.stock_before, a.stock_delta, a.stock_after, a.employee_id, e.name AS employee_name,
       a.actor_login, a.reason, a.operation, a.reference_id
FROM dbo.StockAudit AS a
LEFT JOIN dbo.Ingredient AS i ON i.ingredient_id = a.ingredient_id
LEFT JOIN dbo.Employee AS e ON e.employee_id = a.employee_id
WHERE a.stock_delta > 0 AND a.operation IN (N'补库', N'调整', N'补货入库');
GO
GRANT SELECT ON teabar_api.vw_RestockHistory TO teabar_manager;
IF NOT EXISTS (SELECT 1 FROM sys.extended_properties WHERE class = 0 AND name = N'TeabarDB.Phase3AB.Installed')
    EXEC sys.sp_addextendedproperty N'TeabarDB.Phase3AB.Installed', N'1';
