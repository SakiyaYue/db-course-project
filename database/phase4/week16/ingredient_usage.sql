-- 分开汇总，防止一杯饮品因多种原料重复计入分母
WITH Items AS (
 SELECT i.item_id,i.product_id,i.quantity FROM dbo.OrderItem i
 JOIN dbo.SalesOrder o ON o.order_id=i.order_id
 WHERE o.status=N'已完成' AND o.order_time>='20261127' AND o.order_time<'20261227'
), Cups AS (
 SELECT product_id,SUM(quantity) cups FROM Items GROUP BY product_id
), Used AS (
 SELECT i.product_id,x.ingredient_id,SUM(x.amount) amount FROM Items i
 JOIN dbo.OrderItemIngredient x ON i.item_id=x.item_id GROUP BY i.product_id,x.ingredient_id
), Recent AS (
 SELECT ingredient_id,SUM(consumed) total FROM dbo.DailyStock
 WHERE stock_date BETWEEN '20261220' AND '20261226' GROUP BY ingredient_id HAVING COUNT(*)=7
)
SELECT c.product_id,g.ingredient_id,g.ingredient_name,g.unit,g.stock,c.cups,
 COALESCE(u.amount,0) amount,r.total
FROM Cups c CROSS JOIN dbo.Ingredient g
JOIN Recent r ON r.ingredient_id=g.ingredient_id
LEFT JOIN Used u ON u.product_id=c.product_id AND u.ingredient_id=g.ingredient_id
ORDER BY c.product_id,g.ingredient_id;
