```sql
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
```