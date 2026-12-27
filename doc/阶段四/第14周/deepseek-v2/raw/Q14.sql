-- 使用表：dbo.SalesOrder
-- 关键条件：仅统计状态为“已完成”且下单时间在 2026-10-04 至 2026-12-05（含首尾）的订单；按整单实付计算平均，并统计实付高于该平均值的订单及实收合计
WITH CompletedOrders AS (
    SELECT order_id, total_amount
    FROM dbo.SalesOrder
    WHERE status = N'已完成'
      AND order_time >= '2026-10-04 00:00:00'
      AND order_time < '2026-12-06 00:00:00'
),
Stats AS (
    SELECT AVG(total_amount) AS avg_paid
    FROM CompletedOrders
)
SELECT CAST(ROUND(s.avg_paid, 2) AS decimal(10, 2)) AS avg_paid,
       COUNT(CASE WHEN o.total_amount > s.avg_paid THEN 1 END) AS above_count,
       CAST(ROUND(COALESCE(SUM(CASE WHEN o.total_amount > s.avg_paid THEN o.total_amount END), 0), 2) AS decimal(12, 2)) AS above_sum
FROM Stats AS s
LEFT JOIN CompletedOrders AS o ON 1 = 1
GROUP BY s.avg_paid;