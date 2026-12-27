-- 使用表：dbo.SalesOrder（订单号、下单时间、订单状态）
-- 关键条件：仅筛选 status = N'排队中' 的订单，按 order_time 升序取最早下单的三单（等待时间最长）；不以会员身份过滤
SELECT TOP (3) WITH TIES
    order_id,
    order_time
FROM dbo.SalesOrder
WHERE status = N'排队中'
ORDER BY order_time ASC;