USE [TeabarDB_Phase2_Test];
GO
SET NOCOUNT ON;

-- Q10 | DeepSeek Flash | V1 | Group totals
-- 使用表: dbo.SalesOrder
-- 关键条件: status = N'已完成'；order_time 在 2026-10-04 至 2026-12-05（含）区间；member_id 非空为会员单，guest_id 非空为游客单
WITH completed_orders AS (
    SELECT
        member_id,
        guest_id,
        total_amount
    FROM dbo.SalesOrder
    WHERE status = N'已完成'
      AND order_time >= '2026-10-04T00:00:00'
      AND order_time <  '2026-12-06T00:00:00'
)
SELECT
    COUNT(CASE WHEN member_id IS NOT NULL THEN 1 END)              AS member_order_count,
    COUNT(CASE WHEN guest_id  IS NOT NULL THEN 1 END)              AS guest_order_count,
    COUNT(*)                                                        AS total_order_count,
    CAST(SUM(total_amount) AS decimal(14,2))                       AS total_received_amount,
    CAST(SUM(total_amount) / NULLIF(COUNT(*), 0) AS decimal(14,2)) AS avg_amount_per_order
FROM completed_orders;

-- Q10 | DeepSeek Flash | V2 | Group totals
-- 表：dbo.SalesOrder
-- 条件：已完成订单，order_time 在 2026-10-04 至 2026-12-05（含首尾），按会员/游客分组统计订单数、实收合计和平均每单实收
WITH customer_types AS (
    SELECT 1 AS type_order, N'会员' AS customer_type
    UNION ALL
    SELECT 2 AS type_order, N'游客' AS customer_type
),
completed_orders AS (
    SELECT
        CASE WHEN member_id IS NOT NULL THEN N'会员' ELSE N'游客' END AS customer_type,
        COUNT(*) AS order_count,
        SUM(total_amount) AS total_paid,
        AVG(total_amount) AS avg_paid
    FROM dbo.SalesOrder
    WHERE status = N'已完成'
      AND order_time >= '2026-10-04T00:00:00'
      AND order_time < '2026-12-06T00:00:00'
    GROUP BY CASE WHEN member_id IS NOT NULL THEN N'会员' ELSE N'游客' END
)
SELECT
    ct.customer_type,
    COALESCE(co.order_count, 0) AS order_count,
    CAST(COALESCE(co.total_paid, 0) AS decimal(18,2)) AS total_paid,
    CAST(COALESCE(co.avg_paid, 0) AS decimal(18,2)) AS avg_paid_per_order
FROM customer_types AS ct
LEFT JOIN completed_orders AS co
    ON co.customer_type = ct.customer_type
ORDER BY ct.type_order;

-- Q10 | Group totals | Results: V1 (top), V2 (bottom)
