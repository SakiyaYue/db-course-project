-- 使用表：dbo.SalesOrder、dbo.OrderItem、dbo.Product
-- 关键条件：仅统计当前状态为“制作中”的订单，按商品汇总杯数与涉及订单数，按下单明细数量降序、商品编号升序展示
SELECT
    p.product_id,
    p.product_name,
    SUM(oi.quantity) AS total_cups,
    COUNT(DISTINCT so.order_id) AS order_count
FROM dbo.SalesOrder AS so
JOIN dbo.OrderItem AS oi
    ON oi.order_id = so.order_id
JOIN dbo.Product AS p
    ON p.product_id = oi.product_id
WHERE so.status = N'制作中'
GROUP BY p.product_id, p.product_name
ORDER BY total_cups DESC, p.product_id ASC;