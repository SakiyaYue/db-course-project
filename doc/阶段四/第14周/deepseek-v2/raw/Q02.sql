-- 使用表：dbo.Ingredient
-- 关键条件：status = '可用' 且 stock = 0（库存余量为零）
SELECT ingredient_id, ingredient_name, unit, stock, status
FROM dbo.Ingredient
WHERE status = N'可用' AND stock = 0
ORDER BY ingredient_id;