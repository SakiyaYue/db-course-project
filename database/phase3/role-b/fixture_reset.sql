-- Reset only B's reserved B3T identifiers in the independent test database.
IF DB_NAME() NOT IN (N'TeabarDB_Phase3_B_Test', N'TeabarDB_Phase3_AB_Test')
    THROW 52960, N'只能在 B 或 A/B 专用测试库重置夹具。', 1;
SET XACT_ABORT ON;
BEGIN TRANSACTION;

IF OBJECT_ID(N'dbo.CK_B3T_InjectRestockFailure', N'C') IS NOT NULL
    ALTER TABLE dbo.RestockOrder DROP CONSTRAINT CK_B3T_InjectRestockFailure;

DELETE a FROM dbo.ItemAddOn AS a JOIN dbo.OrderItem AS i ON i.item_id = a.item_id WHERE i.order_id LIKE 'B3T%';
DELETE s FROM dbo.ItemSpec AS s JOIN dbo.OrderItem AS i ON i.item_id = s.item_id WHERE i.order_id LIKE 'B3T%';
DELETE g FROM dbo.OrderItemIngredient AS g JOIN dbo.OrderItem AS i ON i.item_id = g.item_id WHERE i.order_id LIKE 'B3T%';
DELETE FROM dbo.OrderItem WHERE order_id LIKE 'B3T%';
DELETE FROM teabar_auth.WebOrderRequest WHERE order_id LIKE 'B3T%';
DELETE FROM dbo.SalesOrder WHERE order_id LIKE 'B3T%';
DELETE FROM dbo.RestockItem WHERE restock_id LIKE 'B3T%';
DELETE FROM dbo.RestockOrder WHERE restock_id LIKE 'B3T%';
DELETE FROM dbo.Recipe WHERE product_id LIKE 'B3T%';
DELETE FROM dbo.ProductSpecification WHERE product_id LIKE 'B3T%';
DELETE FROM dbo.Product WHERE product_id LIKE 'B3T%';
DELETE FROM dbo.ProductCategory WHERE category_id LIKE 'B3T%';
DELETE FROM dbo.Ingredient WHERE ingredient_id LIKE 'B3T%';
DELETE FROM dbo.StockAudit WHERE ingredient_id LIKE 'B3T%';

COMMIT TRANSACTION;
