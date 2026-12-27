-- 使用表：dbo.Product、dbo.Recipe、dbo.Ingredient
-- 关键条件：Product.status = N'在售'；基础配方 Recipe 中存在原料名称为 N'牛奶'
SELECT p.product_id, p.product_name, p.base_price
FROM dbo.Product AS p
WHERE p.status = N'在售'
  AND EXISTS (
      SELECT 1
      FROM dbo.Recipe AS r
      JOIN dbo.Ingredient AS i ON i.ingredient_id = r.ingredient_id
      WHERE r.product_id = p.product_id
        AND i.ingredient_name = N'牛奶'
  )
ORDER BY p.product_id;