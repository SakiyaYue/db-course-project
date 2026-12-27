-- 使用表：dbo.SalesOrder、dbo.OrderItem、dbo.Product
-- 关键条件：已完成订单；order_time 在 2026-10-04 至 2026-12-05（含）内；按日期和 product_id 汇总 quantity，销量并列时以 product_id 升序确定前两名
WITH DailyProductSales AS (
    SELECT
        CAST(so.order_time AS date) AS sale_date,
        oi.product_id,
        p.product_name,
        SUM(oi.quantity) AS cups_sold
    FROM dbo.SalesOrder AS so
    INNER JOIN dbo.OrderItem AS oi
        ON oi.order_id = so.order_id
    INNER JOIN dbo.Product AS p
        ON p.product_id = oi.product_id
    WHERE so.status = N'已完成'
      AND so.order_time >= '2026-10-04T00:00:00'
      AND so.order_time < '2026-12-06T00:00:00'
    GROUP BY
        CAST(so.order_time AS date),
        oi.product_id,
        p.product_name
),
Ranked AS (
    SELECT
        sale_date,
        product_id,
        product_name,
        cups_sold,
        ROW_NUMBER() OVER (
            PARTITION BY sale_date
            ORDER BY cups_sold DESC, product_id ASC
        ) AS rn
    FROM DailyProductSales
)
SELECT
    sale_date,
    product_id,
    product_name,
    cups_sold
FROM Ranked
WHERE rn <= 2
ORDER BY sale_date ASC, rn ASC;