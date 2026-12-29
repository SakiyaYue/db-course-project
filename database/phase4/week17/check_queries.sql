-- 只读核对第14周回放。各结果集按题号排列，供人工检查两轮答案。
IF DB_NAME()<>N'TeabarDB_Phase3_AB_Test' THROW 53250,N'请使用第三阶段联测库',1;
SET NOCOUNT ON;
DECLARE @start date='20261004', @day date='20261205', @end date='20261206';
-- Q01、Q02、Q03
SELECT product_id,product_name,base_price FROM dbo.Product WHERE status=N'在售' AND base_price<=7
ORDER BY base_price,product_id;
SELECT ingredient_id,ingredient_name,unit,stock,status FROM dbo.Ingredient WHERE stock=0 AND status=N'可用';
SELECT TOP(3) order_id,order_time FROM dbo.SalesOrder WHERE status=N'排队中' ORDER BY order_time,order_id;
-- Q04、Q05、Q06
SELECT COUNT(*) AS orders, COALESCE(SUM(total_amount),0) AS paid,COALESCE(SUM(total_discount),0) AS discount
FROM dbo.SalesOrder WHERE member_id='M001' AND status=N'已完成' AND order_time>=@day AND order_time<@end;
SELECT p.product_id,p.product_name,p.base_price FROM dbo.Product p JOIN dbo.Recipe r ON p.product_id=r.product_id
JOIN dbo.Ingredient g ON r.ingredient_id=g.ingredient_id WHERE p.status=N'在售' AND g.ingredient_name=N'牛奶';
SELECT i.product_id,SUM(i.quantity) AS cups,COUNT(DISTINCT i.order_id) AS orders
FROM dbo.OrderItem i JOIN dbo.SalesOrder o ON o.order_id=i.order_id WHERE o.status=N'制作中'
GROUP BY i.product_id ORDER BY cups DESC;
-- Q07 逐个规格核对，避免连接后重复累计。
SELECT o.member_id,o.order_id,i.item_id,i.product_name_snapshot,i.quantity,i.paid_amount,o.total_amount,
       s.spec_type,s.spec_name_snapshot,a.addon_name_snapshot
FROM dbo.SalesOrder o JOIN dbo.OrderItem i ON i.order_id=o.order_id
JOIN dbo.ItemSpec s ON s.item_id=i.item_id LEFT JOIN dbo.ItemAddOn a ON a.item_id=i.item_id
WHERE o.order_id='O001' AND o.member_id='M001' ORDER BY i.item_id,s.spec_type;
-- Q08 列出所有候选价格，再判断是否超过预算。
SELECT p.product_id,p.product_name,p.base_price,ps.price_delta,a.price,p.base_price+ps.price_delta+a.price AS price
FROM dbo.Product p JOIN dbo.ProductSpecification ps ON ps.product_id=p.product_id
JOIN dbo.Specification s ON s.spec_id=ps.spec_id CROSS JOIN dbo.AddOn a
WHERE p.status=N'在售' AND p.product_name LIKE N'%奶茶%' AND s.spec_name=N'大杯'
AND ps.status=N'可用' AND a.status=N'可用' AND a.addon_name LIKE N'%芋圆%';
-- Q09、Q10
SELECT s.spec_name_snapshot,SUM(i.quantity) AS cups
FROM dbo.SalesOrder o JOIN dbo.OrderItem i ON i.order_id=o.order_id JOIN dbo.ItemSpec s ON s.item_id=i.item_id
WHERE o.status=N'已完成' AND o.member_id='M001' AND s.spec_type=N'杯型' AND o.order_time>=@start AND o.order_time<@end
GROUP BY s.spec_name_snapshot ORDER BY cups DESC;
SELECT o.order_id,o.member_id,o.total_amount FROM dbo.SalesOrder o
WHERE o.status=N'已完成' AND o.order_time>=@start AND o.order_time<@end ORDER BY o.order_id;
-- Q11、Q12、Q13
SELECT COUNT(*) AS orders FROM dbo.SalesOrder WHERE status=N'已完成' AND order_time>=@day AND order_time<@end;
SELECT product_id,product_name,base_price FROM dbo.Product WHERE status=N'在售' ORDER BY base_price,product_id;
SELECT DISTINCT i.product_id FROM dbo.OrderItem i JOIN dbo.SalesOrder o ON i.order_id=o.order_id
WHERE o.status=N'已完成' AND o.member_id='M001';
SELECT g.ingredient_id,g.stock,SUM(u.amount) AS required
FROM dbo.OrderItemIngredient u JOIN dbo.Ingredient g ON g.ingredient_id=u.ingredient_id
JOIN dbo.OrderItem i ON i.item_id=u.item_id JOIN dbo.SalesOrder o ON i.order_id=o.order_id
WHERE o.status=N'已完成' AND o.order_time>=@day AND o.order_time<@end GROUP BY g.ingredient_id,g.stock;
-- Q14 用 Q10 三笔实付手算。Q15 先列出每一天的所有商品，人工判断并列。
SELECT CAST(o.order_time AS date) AS sale_date,i.product_id,SUM(i.quantity) AS cups
FROM dbo.SalesOrder o JOIN dbo.OrderItem i ON i.order_id=o.order_id
WHERE o.status=N'已完成' AND o.order_time>=@start AND o.order_time<@end
GROUP BY CAST(o.order_time AS date),i.product_id ORDER BY sale_date,cups DESC,i.product_id;
