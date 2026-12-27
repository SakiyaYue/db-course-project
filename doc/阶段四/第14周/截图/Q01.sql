USE [TeabarDB_Phase2_Test];
GO
/* Q01 | V1 | Markdown
```sql
-- 用到表：dbo.Product（当前商品，取 product_id、product_name、base_price、status）
-- 关键条件：status = N'在售' 且 base_price <= 7.00，按 base_price 升序（同价按商品编号）；商品名允许重名，故一并输出商品编号
SELECT
    p.product_id,
    p.product_name,
    p.base_price
FROM dbo.Product AS p
WHERE p.status = N'在售'
  AND p.base_price <= 7.00
ORDER BY p.base_price ASC, p.product_id ASC;
```
*/

-- Q01 | V2 | T-SQL
-- 使用表：dbo.Product
-- 关键条件：status = N'在售' 且 base_price <= 7.00，按基础价升序、商品编号升序展示
SELECT product_id, product_name, base_price
FROM dbo.Product
WHERE status = N'在售'
  AND base_price <= 7.00
ORDER BY base_price ASC, product_id ASC;
