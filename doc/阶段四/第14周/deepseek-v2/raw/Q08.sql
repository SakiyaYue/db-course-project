-- 使用表：dbo.Product、dbo.ProductSpecification、dbo.Specification、dbo.AddOn
-- 关键条件：商品在售且商品名含“奶茶”，存在可用的杯型“大杯”规格与可用的芋圆加料，按当前基础价+大杯差价+加料价合计不超 10.00 元，按下单前菜单价计算并保留两位小数
WITH TaroAddon AS (
    SELECT TOP (1)
        a.addon_id,
        a.addon_name,
        a.price
    FROM dbo.AddOn AS a
    WHERE a.status = N'可用'
      AND a.addon_name LIKE N'%芋圆%'
    ORDER BY a.price ASC, a.addon_id ASC
),
LargeCup AS (
    SELECT
        ps.product_id,
        s.spec_name,
        ps.price_delta
    FROM dbo.ProductSpecification AS ps
    INNER JOIN dbo.Specification AS s
        ON s.spec_id = ps.spec_id
       AND s.spec_type = N'杯型'
    WHERE ps.status = N'可用'
      AND s.spec_name = N'大杯'
)
SELECT
    p.product_id,
    p.product_name,
    CAST(p.base_price AS decimal(12,2)) AS base_price,
    lc.spec_name,
    CAST(lc.price_delta AS decimal(12,2)) AS large_price_delta,
    ta.addon_name,
    CAST(ta.price AS decimal(12,2)) AS addon_price,
    CAST(p.base_price + lc.price_delta + ta.price AS decimal(12,2)) AS combo_price
FROM dbo.Product AS p
INNER JOIN LargeCup AS lc
    ON lc.product_id = p.product_id
CROSS JOIN TaroAddon AS ta
WHERE p.status = N'在售'
  AND p.product_name LIKE N'%奶茶%'
  AND p.base_price + lc.price_delta + ta.price <= 10.00
ORDER BY combo_price ASC, p.product_id ASC;