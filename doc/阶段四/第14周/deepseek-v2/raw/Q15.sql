-- 使用表：SalesOrder、OrderItem、Product
-- 关键条件：按下单日期统计 2026-10-04 至 2026-12-05（含首尾），仅统计已完成订单，按每日商品销量杯数 DENSE_RANK 取前两名并保留并列
WITH DailyProductSales AS (
    SELECT
        CAST(so.order_time AS date) AS order_date,
        oi.product_id,
        p.product_name,
        SUM(oi.quantity) AS cups_sold
    FROM dbo.SalesOrder AS so
    JOIN dbo.OrderItem AS oi
        ON oi.order_id = so.order_id
    JOIN dbo.Product AS p
        ON p.product_id = oi.product_id
    WHERE so.status = N'已完成'
      AND so.order_time >= '2026-10-04'
      AND so.order_time < '2026-12-06'
    GROUP BY
        CAST(so.order_time AS date),
        oi.product_id,
        p.product_name
),
RankedSales AS (
    SELECT
        order_date,
        product_id,
        product_name,
        cups_sold,
        DENSE_RANK() OVER (
            PARTITION BY order_date
            ORDER BY cups_sold DESC
        ) AS sales_rank
    FROM DailyProductSales
)
SELECT
    order_date,
    sales_rank,
    product_id,
    product_name,
    cups_sold
FROM RankedSales
WHERE sales_rank <= 2
ORDER BY
    order_date,
    sales_rank,
    product_id;
