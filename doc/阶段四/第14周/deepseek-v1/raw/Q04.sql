-- 使用表：dbo.SalesOrder（统计会员当日已完成订单的实付与优惠）
-- 关键条件：member_id = 'M001'，order_time 在 2026-12-05 当天，status = N'已完成'
SELECT
    COUNT(*) AS completed_order_count,
    COALESCE(SUM(total_amount), 0) AS total_paid_amount,
    COALESCE(SUM(total_discount), 0) AS total_discount_amount
FROM dbo.SalesOrder
WHERE member_id = 'M001'
  AND order_time >= '2026-12-05T00:00:00'
  AND order_time < '2026-12-06T00:00:00'
  AND status = N'已完成';