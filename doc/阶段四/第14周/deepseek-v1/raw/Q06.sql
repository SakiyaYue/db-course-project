-- 使用表：dbo.SalesOrder、dbo.OrderItem
-- 关键条件：SalesOrder.status = N'制作中'，按 OrderItem.product_id 汇总杯数并统计去重订单数
SELECT
    oi.product_id,
    MAX(oi.product_name_snapshot) AS product_name,
    SUM(oi.quantity) AS total_cups,
    COUNT(DISTINCT oi.order_id) AS order_count
FROM dbo.SalesOrder AS o
INNER JOIN dbo.OrderItem AS oi
    ON oi.order_id = o.order_id
WHERE o.status = N'制作中'
GROUP BY oi.product_id
ORDER BY total_cups DESC, order_count DESC, oi.product_id;