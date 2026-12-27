-- 使用表：dbo.SalesOrder、dbo.OrderItem、dbo.ItemSpec
-- 关键条件：会员编号 M001、订单状态“已完成”、下单时间 2026-10-04 至 2026-12-05（含首尾）、规格类型“杯型”
WITH CupTotals AS (
    SELECT
        i.spec_name_snapshot AS cup_type,
        SUM(oi.quantity) AS total_cups
    FROM dbo.SalesOrder AS o
    JOIN dbo.OrderItem AS oi
        ON oi.order_id = o.order_id
    JOIN dbo.ItemSpec AS i
        ON i.item_id = oi.item_id
    WHERE o.member_id = 'M001'
      AND o.status = N'已完成'
      AND o.order_time >= CONVERT(datetime2(0), '2026-10-04T00:00:00')
      AND o.order_time < CONVERT(datetime2(0), '2026-12-06T00:00:00')
      AND i.spec_type = N'杯型'
    GROUP BY i.spec_name_snapshot
)
SELECT
    cup_type,
    total_cups,
    RANK() OVER (ORDER BY total_cups DESC) AS cup_rank
FROM CupTotals
ORDER BY total_cups DESC, cup_type;