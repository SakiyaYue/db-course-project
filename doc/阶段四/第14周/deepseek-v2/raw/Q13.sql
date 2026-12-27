-- 使用表：SalesOrder、OrderItem、OrderItemIngredient、Ingredient
-- 关键条件：统计 2026-12-05 已完成订单的原料需求快照并按原料汇总，与当前库存比较，仅返回需求大于库存的原料；原料快照 amount 已是整行用量，不再乘 quantity
WITH RebuildNeed AS (
    SELECT
        oii.ingredient_id,
        SUM(oii.amount) AS need_amount
    FROM dbo.SalesOrder AS so
    JOIN dbo.OrderItem AS oi
        ON oi.order_id = so.order_id
    JOIN dbo.OrderItemIngredient AS oii
        ON oii.item_id = oi.item_id
    WHERE so.status = N'已完成'
      AND so.order_time >= CAST('2026-12-05' AS datetime2(0))
      AND so.order_time < CAST('2026-12-06' AS datetime2(0))
    GROUP BY oii.ingredient_id
)
SELECT
    i.ingredient_id,
    i.ingredient_name,
    i.unit,
    i.stock AS current_stock,
    rn.need_amount AS required_amount,
    rn.need_amount - i.stock AS shortage_amount
FROM RebuildNeed AS rn
JOIN dbo.Ingredient AS i
    ON i.ingredient_id = rn.ingredient_id
WHERE rn.need_amount > i.stock
ORDER BY shortage_amount DESC, i.ingredient_id ASC;