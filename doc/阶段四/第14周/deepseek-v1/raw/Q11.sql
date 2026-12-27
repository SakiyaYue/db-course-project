-- 使用表：dbo.Product（在售商品）、dbo.OrderItem（销售明细及杯数/实付）、dbo.SalesOrder（已完成订单及下单时间）
-- 关键条件：Product.status = N'在售'；SalesOrder.status = N'已完成' 且 order_time 在 2026-12-05 当天；左连销售汇总以保留零销量商品
WITH CompletedItemSales AS (
    SELECT
        oi.product_id,
        SUM(oi.quantity) AS cups_sold,
        SUM(ISNULL(oi.paid_amount, 0)) AS revenue
    FROM dbo.SalesOrder AS so
    JOIN dbo.OrderItem AS oi
        ON oi.order_id = so.order_id
    WHERE so.status = N'已完成'
      AND so.order_time >= CAST('2026-12-05' AS datetime2(0))
      AND so.order_time <  CAST('2026-12-06' AS datetime2(0))
    GROUP BY oi.product_id
)
SELECT
    p.product_id,
    p.product_name,
    ISNULL(s.cups_sold, 0) AS cups_sold,
    ISNULL(s.revenue, 0) AS revenue
FROM dbo.Product AS p
LEFT JOIN CompletedItemSales AS s
    ON s.product_id = p.product_id
WHERE p.status = N'在售'
ORDER BY p.product_id;