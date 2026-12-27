```sql
-- 使用表：SalesOrder（核对订单归属）、OrderItem（饮品与数量、金额）、ItemSpec（规格快照）、ItemAddOn（加料快照）
-- 关键条件：order_id='O001' 且 member_id='M001'（仅限当前会员本人），按明细汇总规格与加料，金额取明细实付与整单实付
WITH item_spec AS (
    SELECT s.item_id,
           STRING_AGG(CONCAT(s.spec_type, N'：', s.spec_name_snapshot), N'；')
               WITHIN GROUP (ORDER BY s.spec_type) AS spec_text
    FROM dbo.ItemSpec AS s
    GROUP BY s.item_id
),
item_addon AS (
    SELECT a.item_id,
           STRING_AGG(CONCAT(a.addon_name_snapshot, N'（', CONVERT(varchar(20), a.price_snapshot), N' 元/杯）'), N'；')
               WITHIN GROUP (ORDER BY a.addon_name_snapshot) AS addon_text
    FROM dbo.ItemAddOn AS a
    GROUP BY a.item_id
)
SELECT o.order_id,
       o.order_time,
       o.status,
       i.item_id,
       i.product_name_snapshot,
       i.quantity,
       ISNULL(sp.spec_text, N'未选规格') AS spec_text,
       ISNULL(ad.addon_text, N'未加料') AS addon_text,
       i.unit_price,
       i.sub_amount,
       i.product_discount,
       i.reduction_share,
       i.paid_amount,
       o.total_amount
FROM dbo.SalesOrder AS o
JOIN dbo.OrderItem AS i
  ON i.order_id = o.order_id
LEFT JOIN item_spec AS sp
  ON sp.item_id = i.item_id
LEFT JOIN item_addon AS ad
  ON ad.item_id = i.item_id
WHERE o.order_id = 'O001'
  AND o.member_id = 'M001'
ORDER BY i.item_id;
```