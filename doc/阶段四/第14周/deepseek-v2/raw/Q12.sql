-- 使用表：dbo.Product、dbo.OrderItem、dbo.SalesOrder
-- 关键条件：Product.status='在售'；排除会员 M001 在已完成订单中买过的商品；按基础价从低到高排序
SELECT p.product_id,
       p.product_name,
       p.base_price
FROM dbo.Product AS p
WHERE p.status = N'在售'
  AND NOT EXISTS (
      SELECT 1
      FROM dbo.OrderItem AS oi
      INNER JOIN dbo.SalesOrder AS so
          ON so.order_id = oi.order_id
      WHERE oi.product_id = p.product_id
        AND so.member_id = 'M001'
        AND so.status = N'已完成'
  )
ORDER BY p.base_price ASC, p.product_id ASC;