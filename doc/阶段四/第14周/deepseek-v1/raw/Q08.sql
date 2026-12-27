```sql
-- 用到表：dbo.Product、dbo.ProductSpecification、dbo.Specification、dbo.AddOn
-- 关键条件：商品在售且名称含“奶茶”，可选可用“大杯”杯型，芋圆加料可用，单杯当前价=基础价+大杯差价+加料价，且不超过10元
WITH MilkTeaProduct AS (
    SELECT p.product_id, p.product_name, p.base_price
    FROM dbo.Product AS p
    WHERE p.status = N'在售'
      AND p.product_name LIKE N'%奶茶%'
),
BigCupSpec AS (
    SELECT ps.product_id, ps.price_delta
    FROM dbo.ProductSpecification AS ps
    INNER JOIN dbo.Specification AS s
        ON s.spec_id = ps.spec_id
    WHERE ps.status = N'可用'
      AND s.spec_type = N'杯型'
      AND s.spec_name = N'大杯'
),
YuyuanAddon AS (
    SELECT a.addon_id, a.addon_name, a.price
    FROM dbo.AddOn AS a
    WHERE a.status = N'可用'
      AND a.addon_name LIKE N'%芋圆%'
)
SELECT
    mp.product_id,
    mp.product_name,
    mp.base_price,
    bc.price_delta AS big_cup_delta,
    ya.addon_name,
    ya.price AS addon_price,
    CAST(mp.base_price + bc.price_delta + ya.price AS decimal(10,2)) AS estimated_unit_price
FROM MilkTeaProduct AS mp
INNER JOIN BigCupSpec AS bc
    ON bc.product_id = mp.product_id
CROSS JOIN YuyuanAddon AS ya
WHERE mp.base_price + bc.price_delta + ya.price <= 10.00
ORDER BY estimated_unit_price, mp.product_id;
```