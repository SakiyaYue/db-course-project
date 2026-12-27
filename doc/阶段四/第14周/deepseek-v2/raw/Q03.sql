-- 使用表：dbo.SalesOrder
-- 关键条件：status 为排队中；按下单时间升序、订单号升序取前 3 单
SELECT TOP (3)
    order_id,
    order_time
FROM dbo.SalesOrder
WHERE status = N'排队中'
ORDER BY order_time ASC, order_id ASC;