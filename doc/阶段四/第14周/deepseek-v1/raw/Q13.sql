-- 使用表：SalesOrder、OrderItem、OrderItemIngredient、Ingredient
-- 关键条件：仅统计 SalesOrder.status = N'已完成' 且 order_time 在 2026-12-05 当天的订单；按明细原料快照汇总重新制作所需用量，并与 Ingredient.stock 比较，仅返回需求量大于当前库存的原料
WITH RequiredIngredient AS (
    SELECT
        oii.ingredient_id,
        SUM(oii.amount) AS required_amount
    FROM dbo.SalesOrder AS so
    JOIN dbo.OrderItem AS oi
        ON oi.order_id = so.order_id
    JOIN dbo.OrderItemIngredient AS oii
        ON oii.item_id = oi.item_id
    WHERE so.status = N'已完成'
      AND so.order_time >= '2026-12-05T00:00:00'
      AND so.order_time < '2026-12-06T00:00:00'
    GROUP BY oii.ingredient_id
)
SELECT
    i.ingredient_id,
    i.ingredient_name,
    i.unit,
    r.required_amount,
    i.stock AS current_stock,
    r.required_amount - i.stock AS shortage_amount
FROM RequiredIngredient AS r
JOIN dbo.Ingredient AS i
    ON i.ingredient_id = r.ingredient_id
WHERE r.required_amount > i.stock
ORDER BY i.ingredient_id;