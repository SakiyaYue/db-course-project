-- 使用表：SalesOrder、OrderItem、ItemSpec、ItemAddOn
-- 关键条件：order_id='O001' 且 member_id='M001'，仅统计已完成订单；按明细汇总规格与加料，金额保留两位小数
WITH SpecAgg AS (
    SELECT
        s.item_id,
        STRING_AGG(CONVERT(nvarchar(max), s.spec_type + N'：' + s.spec_name_snapshot), N'，')
            WITHIN GROUP (ORDER BY s.spec_type, s.spec_name_snapshot) AS spec_desc
    FROM dbo.ItemSpec AS s
    GROUP BY s.item_id
),
AddonAgg AS (
    SELECT
        a.item_id,
        STRING_AGG(CONVERT(nvarchar(max), a.addon_name_snapshot), N'，')
            WITHIN GROUP (ORDER BY a.addon_name_snapshot) AS addon_desc
    FROM dbo.ItemAddOn AS a
    GROUP BY a.item_id
)
SELECT
    o.order_id,
    oi.product_name_snapshot AS drink_name,
    oi.quantity,
    COALESCE(sa.spec_desc, N'无') AS spec_desc,
    COALESCE(aa.addon_desc, N'无') AS addon_desc,
    CAST(oi.paid_amount AS decimal(10,2)) AS item_paid_amount,
    CAST(o.total_amount AS decimal(10,2)) AS order_paid_amount
FROM dbo.SalesOrder AS o
JOIN dbo.OrderItem AS oi
    ON oi.order_id = o.order_id
LEFT JOIN SpecAgg AS sa
    ON sa.item_id = oi.item_id
LEFT JOIN AddonAgg AS aa
    ON aa.item_id = oi.item_id
WHERE o.order_id = 'O001'
  AND o.member_id = 'M001'
  AND o.status = N'已完成'
ORDER BY oi.item_id;