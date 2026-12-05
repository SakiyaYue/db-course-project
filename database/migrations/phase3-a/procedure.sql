-- Internal primitive. Each caller owns the transaction. No Web role receives EXECUTE.
CREATE OR ALTER PROCEDURE teabar_api.usp_ApplyStockDelta
    @ingredient_id varchar(10), @delta decimal(18,2), @operation nvarchar(32),
    @reference varchar(10)=NULL, @employee varchar(10)=NULL, @reason nvarchar(200)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @@TRANCOUNT=0 THROW 52901,N'库存写入需要事务。',1;
    DECLARE @op sql_variant=SESSION_CONTEXT(N'stock_operation'), @ref sql_variant=SESSION_CONTEXT(N'stock_reference'),
            @emp sql_variant=SESSION_CONTEXT(N'stock_employee'), @why sql_variant=SESSION_CONTEXT(N'stock_reason');
    BEGIN TRY
        EXEC sys.sp_set_session_context N'stock_operation',@operation;
        EXEC sys.sp_set_session_context N'stock_reference',@reference;
        EXEC sys.sp_set_session_context N'stock_employee',@employee;
        EXEC sys.sp_set_session_context N'stock_reason',@reason;
        UPDATE dbo.Ingredient WITH (UPDLOCK,HOLDLOCK) SET stock=stock+@delta
        WHERE ingredient_id=@ingredient_id AND stock+@delta BETWEEN 0 AND 99999999.99
          AND (unit<>N'个' OR @delta=FLOOR(@delta))
          AND (@operation<>N'订单完成' OR status=N'可用');
        IF @@ROWCOUNT<>1 THROW 52016,N'原料不可用或调整超出库存范围。',1;
    END TRY
    BEGIN CATCH
        EXEC sys.sp_set_session_context N'stock_operation',@op;
        EXEC sys.sp_set_session_context N'stock_reference',@ref;
        EXEC sys.sp_set_session_context N'stock_employee',@emp;
        EXEC sys.sp_set_session_context N'stock_reason',@why;
        THROW;
    END CATCH;
    EXEC sys.sp_set_session_context N'stock_operation',@op;
    EXEC sys.sp_set_session_context N'stock_reference',@ref;
    EXEC sys.sp_set_session_context N'stock_employee',@emp;
    EXEC sys.sp_set_session_context N'stock_reason',@why;
END;
GO
CREATE OR ALTER PROCEDURE teabar_api.usp_AdjustStock
    @ingredient_id varchar(10), @operation nvarchar(10), @amount decimal(10,2),
    @employee_id varchar(10)=NULL,@reason nvarchar(200)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;
    IF ISNULL(IS_ROLEMEMBER('teabar_clerk'),0)+ISNULL(IS_ROLEMEMBER('teabar_manager'),0)=0
        THROW 52101,N'需要店员或店长身份。',1;
    IF @operation IS NULL OR @amount IS NULL OR @operation NOT IN (N'调整',N'补库',N'盘点')
        OR (@operation=N'调整' AND @amount=0) OR (@operation=N'盘点' AND @amount<0)
        OR (@operation=N'补库' AND @amount<=0)
        THROW 52110,N'库存操作或数量无效。',1;
    IF @operation=N'调整' OR @employee_id IS NOT NULL OR @reason IS NOT NULL
        IF @employee_id IS NULL OR NULLIF(LTRIM(RTRIM(@reason)),N'') IS NULL
            THROW 52902,N'请提供经手员工和调整原因。',1;
    DECLARE @own bit=IIF(@@TRANCOUNT=0,1,0), @stock decimal(10,2), @unit nvarchar(10), @delta decimal(10,2);
    IF @own=1 BEGIN TRANSACTION;
    ELSE SAVE TRANSACTION stock_adjust;
    BEGIN TRY
        IF @employee_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM dbo.Employee WITH (HOLDLOCK) WHERE employee_id=@employee_id AND status=N'在职')
            THROW 52120,N'经手员工不存在或未在职。',1;
        SELECT @unit=unit,@stock=stock FROM dbo.Ingredient WITH(UPDLOCK,HOLDLOCK) WHERE ingredient_id=@ingredient_id;
        IF @unit IS NULL THROW 52109,N'原料不存在。',1;
        IF @unit=N'个' AND @amount<>FLOOR(@amount) THROW 52111,N'计件数量必须为整数。',1;
        SET @delta=CASE WHEN @operation=N'盘点' THEN @amount-@stock ELSE @amount END;
        IF @delta<>0 EXEC teabar_api.usp_ApplyStockDelta @ingredient_id,@delta,@operation,NULL,@employee_id,@reason;
        IF @own=1 COMMIT;
        SELECT @ingredient_id AS ingredient_id,@stock+@delta AS stock,@unit AS unit,@delta AS stock_delta;
    END TRY
    BEGIN CATCH
        IF @own=1 AND XACT_STATE()<>0 ROLLBACK;
        ELSE IF @own=0 AND XACT_STATE()=1 ROLLBACK TRANSACTION stock_adjust;
        THROW;
    END CATCH;
END;
GO
CREATE OR ALTER PROCEDURE teabar_api.usp_AdjustIngredientStock
    @ingredient_id varchar(10),@stock_delta decimal(10,2),@reason nvarchar(200),@employee_id varchar(10)
AS
BEGIN
    SET NOCOUNT ON;
    EXEC teabar_api.usp_AdjustStock @ingredient_id,N'调整',@stock_delta,@employee_id,@reason;
END;
GO
CREATE OR ALTER PROCEDURE teabar_api.usp_SalesStats @start_date date,@end_date date
AS
BEGIN
    SET NOCOUNT ON;
    IF ISNULL(IS_ROLEMEMBER('teabar_manager'),0)=0 THROW 52100,N'仅店长可查看报表。',1;
    IF @start_date IS NULL OR @end_date IS NULL OR @start_date>@end_date THROW 52903,N'销售日期区间无效。',1;
    -- Materialize both aggregations under one serializable read, then release our locks.
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    DECLARE @own bit=IIF(@@TRANCOUNT=0,1,0);
    IF @own=1 BEGIN TRANSACTION;
    BEGIN TRY
        SELECT * INTO #products FROM teabar_api.fn_SalesSummary(@start_date,@end_date);
        SELECT CONVERT(date,o.order_time) AS sale_date,COUNT_BIG(DISTINCT o.order_id) AS order_count,
               SUM(i.paid_amount) AS total_sales INTO #daily
        FROM dbo.SalesOrder o JOIN dbo.OrderItem i ON i.order_id=o.order_id
        WHERE o.status=N'已完成' AND CONVERT(date,o.order_time) BETWEEN @start_date AND @end_date
        GROUP BY CONVERT(date,o.order_time);
        IF @own=1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @own=1 AND XACT_STATE()<>0 ROLLBACK;
        THROW;
    END CATCH;
    DECLARE @orders bigint=(SELECT COALESCE(SUM(order_count),0) FROM #daily);
    SELECT @orders AS order_count,COALESCE(SUM(total_quantity),0) AS total_quantity,
        COALESCE(SUM(total_original_amount),0) AS total_original_amount,
        COALESCE(SUM(total_discount),0) AS total_discount,COALESCE(SUM(total_sales),0) AS total_sales,
        CONVERT(decimal(18,2),COALESCE(SUM(total_sales)/NULLIF(@orders,0),0)) AS average_order_amount
    FROM #products;
    SELECT product_id,product_name,total_quantity,order_count,total_sales FROM #products
    ORDER BY total_quantity DESC,total_sales DESC,product_id;
    WITH dates AS (SELECT @start_date AS sale_date UNION ALL
        SELECT DATEADD(day,1,sale_date) FROM dates WHERE sale_date<@end_date)
    SELECT d.sale_date,COALESCE(s.order_count,0) AS order_count,COALESCE(s.total_sales,0) AS total_sales
    FROM dates d LEFT JOIN #daily s ON s.sale_date=d.sale_date ORDER BY d.sale_date OPTION(MAXRECURSION 0);
END;
GO
GRANT EXECUTE ON teabar_api.usp_AdjustStock TO teabar_clerk,teabar_manager;
GRANT EXECUTE ON teabar_api.usp_AdjustIngredientStock TO teabar_clerk,teabar_manager;
GRANT EXECUTE ON teabar_api.usp_SalesStats TO teabar_manager;
