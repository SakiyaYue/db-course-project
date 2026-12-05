IF DB_NAME() NOT IN (N'TeabarDB_Phase3_B_Test', N'TeabarDB_Phase3_AB_Test')
    THROW 52960, N'只能在 B 或 A/B 专用测试库执行验收。', 1;
GO
SET NOCOUNT ON;
DECLARE @result TABLE (
    category_id VARCHAR(10), parent_id VARCHAR(10), category_name NVARCHAR(50),
    depth INT, category_path VARCHAR(MAX)
);
INSERT @result EXEC teabar_api.usp_CategoryDescendants 'B3TR';
IF (SELECT COUNT(*) FROM @result) <> 3
   OR NOT EXISTS (SELECT 1 FROM @result WHERE category_id = 'B3TG' AND parent_id = 'B3TC'
                  AND depth = 2 AND category_path = '/B3TR/B3TC/B3TG/')
   OR NOT EXISTS (SELECT 1 FROM @result WHERE category_id = 'B3TX' AND depth = 1)
    THROW 52961, N'根节点查询的层级或路径错误。', 1;
SELECT * FROM @result ORDER BY category_path;
DELETE @result;
INSERT @result EXEC teabar_api.usp_CategoryDescendants 'B3TC';
IF (SELECT COUNT(*) FROM @result) <> 1
   OR NOT EXISTS (SELECT 1 FROM @result WHERE category_id = 'B3TG' AND depth = 1)
    THROW 52961, N'中间节点查询没有正确隔离旁支。', 1;
DELETE @result;
INSERT @result EXEC teabar_api.usp_CategoryDescendants 'B3TG';
INSERT @result EXEC teabar_api.usp_CategoryDescendants 'B3TZ';
IF EXISTS (SELECT 1 FROM @result)
    THROW 52961, N'叶子节点或不存在的分类错误返回了后代。', 1;
SELECT 'category.root-middle-leaf-missing' AS test_case, 'PASS' AS outcome;

BEGIN TRANSACTION;
BEGIN TRY
    UPDATE dbo.ProductCategory SET parent_id = 'B3TG' WHERE category_id = 'B3TR';
    EXEC teabar_api.usp_CategoryDescendants 'B3TR';
    THROW 52961, N'分类循环没有被识别。', 1;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    IF ERROR_NUMBER() <> 52959 THROW;
END CATCH;
SELECT 'category.cycle-rejected' AS test_case, 'PASS' AS outcome;
GO
SET NOCOUNT ON;
BEGIN TRY
    EXEC teabar_api.usp_SalesWindows '2090-01-03', '2090-01-01';
    THROW 52961, N'倒置日期范围没有被拒绝。', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 52958 THROW;
END CATCH;
SELECT 'window.invalid-range' AS test_case, 'PASS' AS outcome;

BEGIN TRANSACTION;
-- Synthetic completed sales. No business stock updates are part of this query fixture.
INSERT dbo.SalesOrder(order_id, member_id, order_time, total_amount, status, stock_state)
VALUES ('B3TSBACK', 'M001', '2090-01-01T13:00:00', 12, N'待取餐', N'已扣减'),
       ('B3TSFIRST', 'M001', '2090-01-02T00:00:00', 30, N'待取餐', N'已扣减'),
       ('B3TSLASTP', 'M001', '2090-01-04T23:59:59', 15, N'待取餐', N'已扣减'),
       ('B3TSLASTQ', 'M001', '2090-01-04T09:00:00', 45, N'待取餐', N'已扣减'),
       ('B3TSNEXT', 'M001', '2090-01-05T00:00:00', 90, N'待取餐', N'已扣减'),
       ('B3TSPEND', 'M001', '2090-01-03T09:00:00', 999, N'待取餐', N'待扣减');
INSERT dbo.OrderItem(item_id, order_id, product_id, product_name_snapshot, quantity, base_price_snapshot, unit_price)
VALUES ('B3TSIBACK', 'B3TSBACK', 'B3TP', N'测试商品 P', 1, 12, 12),
       ('B3TSIFIRST', 'B3TSFIRST', 'B3TP', N'测试商品 P', 3, 10, 10),
       ('B3TSILASTP', 'B3TSLASTP', 'B3TP', N'测试商品 P', 1, 15, 15),
       ('B3TSILASTQ', 'B3TSLASTQ', 'B3TQ', N'测试商品 Q', 3, 15, 15),
       ('B3TSINEXT', 'B3TSNEXT', 'B3TQ', N'测试商品 Q', 1, 90, 90),
       ('B3TSIPEND', 'B3TSPEND', 'B3TQ', N'测试商品 Q', 1, 999, 999);
INSERT dbo.OrderItemIngredient(item_id, ingredient_id, amount)
SELECT item_id, product_id, quantity FROM dbo.OrderItem WHERE item_id LIKE 'B3TSI%';
UPDATE dbo.SalesOrder SET status = N'已完成' WHERE order_id LIKE 'B3TS%' AND order_id <> 'B3TSPEND';

-- Result sets: tied at 45, day totals 30/0/60, running totals 30/30/90, averages 14/14/30.
EXEC teabar_api.usp_SalesWindows '2090-01-02', '2090-01-04';
-- An empty day returns an empty ranking and one day with zero totals and moving average.
EXEC teabar_api.usp_SalesWindows '2090-01-20', '2090-01-20';
ROLLBACK TRANSACTION;
