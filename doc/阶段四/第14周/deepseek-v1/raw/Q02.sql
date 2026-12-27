```sql
-- 使用表：dbo.Ingredient（原料当前库存与状态）
-- 关键条件：status = '可用' 且 stock = 0（库存已耗尽但系统仍标记可用），按原料编号输出
SELECT i.ingredient_id,
       i.ingredient_name,
       i.unit,
       i.stock,
       i.status
FROM dbo.Ingredient AS i
WHERE i.status = N'可用'
  AND i.stock = 0
ORDER BY i.ingredient_id;
```