-- 使用表：dbo.SalesOrder（仅此表）
-- 关键条件：status = N'已完成'，order_time 在 2026-10-04 至 2026-12-05（含首尾两日）；以 total_amount 计算每单实付、平均值及超过平均值的订单金额合计
WITH CompletedOrders AS (
    SELECT
        order_id,
        total_amount
    FROM dbo.SalesOrder
    WHERE status = N'已完成'
      AND order_time >= '2026-10-04 00:00:00'
      AND order_time <  '2026-12-06 00:00:00'
),
AvgCompleted AS (
    SELECT AVG(total_amount) AS avg_total_amount
    FROM CompletedOrders
)
SELECT
    a.avg_total_amount AS 平均每单实付,
    COUNT(*) AS 超过平均数订单笔数,
    ISNULL(SUM(o.total_amount), 0) AS 超过平均数订单实付合计
FROM AvgCompleted AS a
LEFT JOIN CompletedOrders AS o
    ON o.total_amount > a.avg_total_amount
GROUP BY a.avg_total_amount;