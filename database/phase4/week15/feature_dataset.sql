-- 在 TeabarDB_Phase4_Test 中运行。日历包含调休与单品停售说明。
-- 先按商品、日期汇总，避免多条规格、加料或原料快照造成重复计数。
WITH Sales AS (
    SELECT CAST(o.order_time AS date) AS sales_date, i.product_id,
           COUNT(DISTINCT o.order_id) AS order_count, SUM(i.quantity) AS sales_qty
    FROM dbo.SalesOrder o JOIN dbo.OrderItem i ON i.order_id=o.order_id
    WHERE o.status=N'已完成' AND o.order_time >= '20260928' AND o.order_time < '20261227'
    GROUP BY CAST(o.order_time AS date), i.product_id
)
SELECT c.sales_date, p.product_id, p.product_name,
       DATEDIFF(day,'20260928',c.sales_date)+1 AS day_index, c.day_of_week,
       CONVERT(int,c.is_weekend) AS is_weekend, CONVERT(int,c.is_holiday) AS is_holiday,
       CONVERT(int,c.is_workday) AS is_workday, IIF(c.paused_product=p.product_id,1,0) AS is_paused,
       CASE WHEN c.paused_product=p.product_id THEN c.pause_reason END AS pause_reason,
       COALESCE(s.order_count,0) AS order_count, COALESCE(s.sales_qty,0) AS sales_qty
FROM dbo.Calendar c CROSS JOIN dbo.Product p
LEFT JOIN Sales s ON s.sales_date=c.sales_date AND s.product_id=p.product_id
WHERE p.status=N'在售' AND c.sales_date BETWEEN '20260928' AND '20261226'
ORDER BY c.sales_date,p.product_id;
