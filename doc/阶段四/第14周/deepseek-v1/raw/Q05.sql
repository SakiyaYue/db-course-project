```sql
-- 使用表：dbo.Product（在售商品）、dbo.Recipe（基础配方）、dbo.Ingredient（原料名称）
-- 关键条件：Product.status = N'在售'，且该商品基础配方 Recipe 中存在原料名含“牛奶”的原料（不含规格调整与加料）
SELECT p.product_id,
       p.product_name
FROM dbo.Product AS p
WHERE p.status = N'在售'
  AND EXISTS (
      SELECT 1
      FROM dbo.Recipe AS r
      JOIN dbo.Ingredient AS i
        ON i.ingredient_id = r.ingredient_id
      WHERE r.product_id = p.product_id
        AND i.ingredient_name LIKE N'%牛奶%'
  )
ORDER BY p.product_id;
```