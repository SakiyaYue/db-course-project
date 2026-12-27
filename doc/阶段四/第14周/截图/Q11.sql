USE [TeabarDB_Phase2_Test];
GO
SET NOCOUNT ON;

-- Q11 | DeepSeek Flash | V2 | Zero sales
-- 使用表：dbo.Product、dbo.OrderItem、dbo.SalesOrder
-- 关键条件：只取当前在售商品；只统计已完成订单；按下单时间取 2026-12-05 全天；未售出商品销量和实收置零
WITH sold AS (
    SELECT
        oi.product_id,
        SUM(oi.quantity) AS cups_sold,
        SUM(oi.paid_amount) AS revenue
    FROM dbo.OrderItem AS oi
    INNER JOIN dbo.SalesOrder AS o
        ON o.order_id = oi.order_id
    WHERE o.status = N'已完成'
      AND o.order_time >= '2026-12-05 00:00:00'
      AND o.order_time < '2026-12-06 00:00:00'
    GROUP BY oi.product_id
)
SELECT
    p.product_id,
    p.product_name,
    ISNULL(s.cups_sold, 0) AS cups_sold,
    CAST(ISNULL(s.revenue, 0) AS decimal(12,2)) AS revenue
FROM dbo.Product AS p
LEFT JOIN sold AS s
    ON s.product_id = p.product_id
WHERE p.status = N'在售'
ORDER BY p.product_id;
