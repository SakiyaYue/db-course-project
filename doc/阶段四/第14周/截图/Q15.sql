USE [TeabarDB_Phase2_Test];
GO
SET NOCOUNT ON;

-- Q15 | DeepSeek Flash | V1 | Daily ranking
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

-- Q15 | DeepSeek Flash | V2 | Daily ranking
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

-- Q15 | Daily ranking | Results: V1 (top), V2 (bottom)
