-- 使用表：dbo.SalesOrder
-- 关键条件：member_id = 'M001'（当前会员），下单时间 2026-12-05 全天，status = '已完成'，仅统计已完成订单
SELECT
    COUNT(*) AS completed_order_count,
    CAST(ISNULL(SUM(total_amount), 0) AS decimal(12, 2)) AS total_paid_amount,
    CAST(ISNULL(SUM(total_discount), 0) AS decimal(12, 2)) AS total_discount_amount
FROM dbo.SalesOrder AS o
WHERE o.member_id = 'M001'
  AND o.status = N'已完成'
  AND o.order_time >= '2026-12-05 00:00:00'
  AND o.order_time < '2026-12-06 00:00:00';