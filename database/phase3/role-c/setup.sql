IF DB_NAME() <> N'TeabarDB_Phase3_AB_Test'
   OR NOT EXISTS (SELECT 1 FROM sys.extended_properties
                  WHERE class = 0 AND name = N'TeabarDB.Phase3AB.Installed')
    THROW 52970, N'只能在 A／B 专用联测库初始化 C3T 数据。', 1;
IF @@TRANCOUNT <> 0
    THROW 52970, N'初始化前请关闭本会话的活动事务。', 1;
SET XACT_ABORT ON;
BEGIN TRANSACTION;

INSERT dbo.Ingredient(ingredient_id, ingredient_name, unit, stock)
VALUES ('C3TP', N'C 测试原料 P', N'个', 10), ('C3TQ', N'C 测试原料 Q', N'个', 8);

INSERT dbo.Product(product_id, product_name, base_price, status)
VALUES ('C3TP', N'C 测试商品 P', 10, N'在售'), ('C3TQ', N'C 测试商品 Q', 10, N'在售');

-- 待取餐订单已保存成交价和原料需求快照，每杯消耗一件同编号原料。
DECLARE @guest_id UNIQUEIDENTIFIER = NEWID();
INSERT dbo.SalesOrder(order_id, guest_id, order_time, total_amount, status, stock_state)
VALUES ('C3TORDER', @guest_id, '20900108', 20, N'待取餐', N'待扣减'),
       ('C3TMULTI', @guest_id, '20900108', 30, N'待取餐', N'待扣减'),
       ('C3TSALE1', @guest_id, '20900108', 60, N'待取餐', N'待扣减'),
       ('C3TSALE2', @guest_id, '20900108', 60, N'待取餐', N'待扣减');

INSERT dbo.OrderItem(item_id, order_id, product_id, product_name_snapshot, quantity, base_price_snapshot, unit_price)
VALUES ('C3TIO', 'C3TORDER', 'C3TP', N'C 测试商品 P', 2, 10, 10),
       ('C3TIMP', 'C3TMULTI', 'C3TP', N'C 测试商品 P', 2, 10, 10),
       ('C3TIMQ', 'C3TMULTI', 'C3TQ', N'C 测试商品 Q', 1, 10, 10),
       ('C3TIS1', 'C3TSALE1', 'C3TP', N'C 测试商品 P', 6, 10, 10),
       ('C3TIS2', 'C3TSALE2', 'C3TP', N'C 测试商品 P', 6, 10, 10);

INSERT dbo.OrderItemIngredient(item_id, ingredient_id, amount)
VALUES ('C3TIO', 'C3TP', 2), ('C3TIMP', 'C3TP', 2), ('C3TIMQ', 'C3TQ', 1),
       ('C3TIS1', 'C3TP', 6), ('C3TIS2', 'C3TP', 6);

INSERT dbo.RestockOrder(restock_id) VALUES ('C3TR');
COMMIT TRANSACTION;
SET XACT_ABORT OFF;
