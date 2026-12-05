-- Reusable P/Q and category suite. Run fixture_reset.sql before reloading.
IF DB_NAME() NOT IN (N'TeabarDB_Phase3_B_Test', N'TeabarDB_Phase3_AB_Test')
    THROW 52960, N'只能在 B 或 A/B 专用测试库装载夹具。', 1;
SET XACT_ABORT ON;
BEGIN TRANSACTION;

INSERT dbo.Ingredient(ingredient_id, ingredient_name, unit, stock)
VALUES ('B3TP', N'测试原料 P', N'个', 10), ('B3TQ', N'测试原料 Q', N'个', 8);

INSERT dbo.ProductCategory(category_id, category_name, parent_id)
VALUES ('B3TR', N'测试根分类', NULL), ('B3TC', N'测试子分类', 'B3TR'),
       ('B3TG', N'测试孙分类', 'B3TC'), ('B3TX', N'测试另一分支', 'B3TR');
INSERT dbo.Product(product_id, product_name, base_price, status, category_id)
VALUES ('B3TP', N'测试商品 P', 10, N'在售', 'B3TG'), ('B3TQ', N'测试商品 Q', 10, N'在售', 'B3TX');
INSERT dbo.Recipe(product_id, ingredient_id, base_amount)
VALUES ('B3TP', 'B3TP', 1), ('B3TQ', 'B3TQ', 1);
INSERT dbo.ProductSpecification(product_id, spec_id, price_delta, status)
SELECT p.product_id, s.spec_id, 0, N'可用'
FROM (VALUES ('B3TP'), ('B3TQ')) AS p(product_id)
CROSS JOIN (VALUES ('S001'), ('S004'), ('S007')) AS s(spec_id);

INSERT dbo.RestockOrder(restock_id) VALUES ('B3TRST'), ('B3TRFAIL'), ('B3TRBAD'), ('B3TRWAIT'), ('B3TRIMP');
INSERT dbo.RestockItem(restock_id, ingredient_id, quantity)
VALUES ('B3TRFAIL', 'B3TP', 1);

-- Ready-to-pick-up orders and frozen consumption for A/B integration.
INSERT dbo.SalesOrder(order_id, member_id, order_time, total_amount, status, stock_state)
VALUES ('B3TO', 'M001', '2090-01-08', 30, N'待取餐', N'待扣减'),
       ('B3TO0', 'M001', '2090-01-08', 100, N'待取餐', N'待扣减'),
       ('B3TOOLD', 'M001', '2090-01-08', 10, N'待取餐', N'已扣减'),
       ('B3TOBAD', 'M001', '2090-01-08', 10, N'待取餐', N'待扣减');
INSERT dbo.OrderItem(item_id, order_id, product_id, product_name_snapshot, quantity, base_price_snapshot, unit_price)
VALUES ('B3TIOP', 'B3TO', 'B3TP', N'测试商品 P', 2, 10, 10),
       ('B3TIOQ', 'B3TO', 'B3TQ', N'测试商品 Q', 1, 10, 10),
       ('B3TIO0', 'B3TO0', 'B3TP', N'测试商品 P', 10, 10, 10),
       ('B3TIOLD', 'B3TOOLD', 'B3TP', N'测试商品 P', 1, 10, 10);
INSERT dbo.OrderItemIngredient(item_id, ingredient_id, amount)
VALUES ('B3TIOP', 'B3TP', 2), ('B3TIOQ', 'B3TQ', 1),
       ('B3TIO0', 'B3TP', 10), ('B3TIOLD', 'B3TP', 1);

COMMIT TRANSACTION;
