-- 使用表：dbo.Product
-- 关键条件：status = N'在售' 且 base_price <= 7.00，按基础价升序、商品编号升序展示
SELECT product_id, product_name, base_price
FROM dbo.Product
WHERE status = N'在售'
  AND base_price <= 7.00
ORDER BY base_price ASC, product_id ASC;