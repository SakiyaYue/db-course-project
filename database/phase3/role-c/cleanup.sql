IF DB_NAME() <> N'TeabarDB_Phase3_AB_Test'
   OR NOT EXISTS (SELECT 1 FROM sys.extended_properties
                  WHERE class = 0 AND name = N'TeabarDB.Phase3AB.Installed')
    THROW 52970, N'只能在 A／B 专用联测库清理 C3T 数据。', 1;
IF @@TRANCOUNT <> 0
    THROW 52970, N'清理前请关闭本会话的活动事务。', 1;
SET XACT_ABORT ON;
BEGIN TRANSACTION;
DELETE g FROM dbo.OrderItemIngredient AS g
JOIN dbo.OrderItem AS i ON i.item_id = g.item_id WHERE i.order_id LIKE 'C3T%';
DELETE FROM dbo.OrderItem WHERE order_id LIKE 'C3T%';
DELETE FROM dbo.SalesOrder WHERE order_id LIKE 'C3T%';
DELETE FROM dbo.RestockItem WHERE restock_id LIKE 'C3T%';
DELETE FROM dbo.RestockOrder WHERE restock_id LIKE 'C3T%';
DELETE FROM dbo.Product WHERE product_id LIKE 'C3T%';
DELETE FROM dbo.Ingredient WHERE ingredient_id LIKE 'C3T%';
DELETE FROM dbo.StockAudit WHERE ingredient_id LIKE 'C3T%';
COMMIT TRANSACTION;
SET XACT_ABORT OFF;
