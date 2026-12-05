CREATE OR ALTER FUNCTION teabar_api.fn_LineDiscount(
    @original_amount decimal(12,2), @is_member int, @category_rate decimal(9,6))
RETURNS TABLE AS RETURN
    SELECT rate AS discount_rate, @original_amount-paid AS product_discount, paid AS discounted_amount
    FROM (SELECT CASE WHEN @is_member=1 AND @category_rate>0.90 THEN 0.90 ELSE @category_rate END AS rate) r
    CROSS APPLY (SELECT CONVERT(decimal(12,2),ROUND(@original_amount*rate,2)) AS paid) p
    WHERE @original_amount>=0 AND @is_member IN (0,1) AND @category_rate BETWEEN 0 AND 1;
GO
CREATE OR ALTER FUNCTION teabar_api.fn_OrderReduction(@discounted_subtotal decimal(12,2))
RETURNS decimal(10,2) AS
BEGIN
    RETURN CASE WHEN @discounted_subtotal>=35 THEN 5 WHEN @discounted_subtotal>=0 THEN 0 END;
END;
GO
CREATE OR ALTER FUNCTION teabar_api.fn_ReorderQty(@ingredient_id varchar(10),@target_stock decimal(18,6))
RETURNS decimal(18,2) AS
BEGIN
    DECLARE @qty decimal(18,2);
    SELECT @qty=CASE WHEN @target_stock<=stock THEN 0
                     WHEN unit=N'个' THEN CEILING(@target_stock-stock)
                     ELSE ROUND(@target_stock-stock,2) END
    FROM dbo.Ingredient WHERE ingredient_id=@ingredient_id AND @target_stock>=0;
    RETURN @qty;
END;
GO
CREATE OR ALTER FUNCTION teabar_api.fn_ForecastReorderQty(@ingredient_id varchar(10),@as_of_date date,@safety_stock decimal(10,2))
RETURNS decimal(18,2) AS
BEGIN
    IF @as_of_date IS NULL OR @safety_stock IS NULL OR @safety_stock<0 RETURN NULL;
    DECLARE @used decimal(20,2);
    SELECT @used=COALESCE(SUM(c.amount),0)
    FROM dbo.SalesOrder o JOIN dbo.OrderItem i ON i.order_id=o.order_id
    JOIN dbo.OrderItemIngredient c ON c.item_id=i.item_id
    WHERE o.status=N'已完成' AND c.ingredient_id=@ingredient_id
      AND o.order_time<@as_of_date AND DATEDIFF(day,o.order_time,@as_of_date)<=7;
    RETURN teabar_api.fn_ReorderQty(@ingredient_id,@used*3/7+@safety_stock);
END;
GO
CREATE OR ALTER FUNCTION teabar_api.fn_SalesSummary(@start_date date,@end_date date)
RETURNS TABLE AS RETURN
    SELECT i.product_id,p.product_name,SUM(CONVERT(bigint,i.quantity)) AS total_quantity,
        COUNT_BIG(DISTINCT o.order_id) AS order_count,SUM(i.sub_amount) AS total_original_amount,
        SUM(i.product_discount+i.reduction_share) AS total_discount,SUM(i.paid_amount) AS total_sales
    FROM dbo.SalesOrder o JOIN dbo.OrderItem i ON i.order_id=o.order_id
    JOIN dbo.Product p ON p.product_id=i.product_id
    WHERE o.status=N'已完成' AND CONVERT(date,o.order_time) BETWEEN @start_date AND @end_date
    GROUP BY i.product_id,p.product_name;
GO
GRANT SELECT ON teabar_api.fn_SalesSummary TO teabar_manager;
GRANT EXECUTE ON teabar_api.fn_ReorderQty TO teabar_clerk,teabar_manager;
GRANT EXECUTE ON teabar_api.fn_ForecastReorderQty TO teabar_clerk,teabar_manager;
