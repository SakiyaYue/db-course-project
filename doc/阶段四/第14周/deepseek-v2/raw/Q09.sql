-- 使用表：dbo.SalesOrder、dbo.OrderItem、dbo.ItemSpec
-- 关键条件：当前会员 M001；下单时间为 2026-10-04 至 2026-12-05（含首尾）；仅统计已完成订单；按杯型快照汇总杯数并用 DENSE_RANK 排名
WITH CupSummary AS (
    SELECT
        ist.spec_id,
        ist.spec_name_snapshot AS cup_type,
        SUM(oi.quantity) AS cups
    FROM dbo.SalesOrder AS so
    JOIN dbo.OrderItem AS oi
        ON oi.order_id = so.order_id
    JOIN dbo.ItemSpec AS ist
        ON ist.item_id = oi.item_id
       AND ist.spec_type = N'杯型'
    WHERE so.member_id = 'M001'
      AND so.status = N'已完成'
      AND so.order_time >= '2026-10-04T00:00:00'
      AND so.order_time < '2026-12-06T00:00:00'
    GROUP BY ist.spec_id, ist.spec_name_snapshot
)
SELECT
    spec_id,
    cup_type,
    cups,
    DENSE_RANK() OVER (ORDER BY cups DESC) AS cup_rank
FROM CupSummary
ORDER BY cup_rank ASC, spec_id ASC;