SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE teabar_api.usp_SalesWindows
    @start_date DATE,
    @end_date DATE
AS
BEGIN
    SET NOCOUNT ON;
    IF @start_date IS NULL OR @end_date IS NULL OR @start_date > @end_date
        THROW 52958, N'销售查询要求有效的起止日期。', 1;

    DECLARE @end_time DATETIME2(0) = DATEADD(SECOND, 86399, CONVERT(DATETIME2(0), @end_date));
    DECLARE @lookback DATE = DATEADD(DAY, -2, IIF(@start_date < CONVERT(DATE, '00010103', 112),
                                                  CONVERT(DATE, '00010103', 112), @start_date));

    -- 1. Rank by realized revenue, using the product id only as a presentation tie-breaker.
    ;WITH totals AS (
        SELECT d.product_id, p.product_name, SUM(CONVERT(BIGINT, d.quantity)) AS cups_sold,
               SUM(d.paid_amount) AS sales_amount
        FROM dbo.SalesOrder AS o
        JOIN teabar_api.vw_OrderLineSettlement AS d ON d.order_id = o.order_id
        JOIN dbo.Product AS p ON p.product_id = d.product_id
        WHERE o.status = N'已完成' AND o.order_time >= @start_date AND o.order_time <= @end_time
        GROUP BY d.product_id, p.product_name
    )
    SELECT DENSE_RANK() OVER (ORDER BY sales_amount DESC) AS sales_rank,
           product_id, product_name, cups_sold, sales_amount
    FROM totals
    ORDER BY sales_rank, product_id;

    -- One calendar row per day, including zero-sales days and the moving-average lookback.
    ;WITH calendar AS (
        SELECT @lookback AS sale_date
        UNION ALL
        SELECT DATEADD(DAY, 1, sale_date) FROM calendar WHERE sale_date < @end_date
    ), daily AS (
        SELECT CONVERT(DATE, order_time) AS sale_date, COUNT_BIG(*) AS order_count,
               SUM(total_amount) AS sales_amount
        FROM dbo.SalesOrder
        WHERE status = N'已完成' AND order_time >= @lookback AND order_time <= @end_time
        GROUP BY CONVERT(DATE, order_time)
    )
    SELECT c.sale_date, COALESCE(d.order_count, 0) AS order_count,
           COALESCE(d.sales_amount, CONVERT(DECIMAL(38,2), 0)) AS sales_amount
    INTO #SalesDays
    FROM calendar AS c LEFT JOIN daily AS d ON d.sale_date = c.sale_date
    OPTION (MAXRECURSION 0);

    -- 2. Accumulate from the first requested day, in ascending calendar order.
    SELECT sale_date, order_count, sales_amount,
           SUM(sales_amount) OVER (ORDER BY sale_date ROWS UNBOUNDED PRECEDING) AS running_sales_amount
    FROM #SalesDays
    WHERE sale_date >= @start_date
    ORDER BY sale_date;

    -- 3. Calculate the current and previous two calendar days before filtering to the range.
    ;WITH moving AS (
        SELECT sale_date, sales_amount,
               AVG(sales_amount) OVER (ORDER BY sale_date ROWS BETWEEN 2 PRECEDING AND CURRENT ROW) AS average_value
        FROM #SalesDays
    )
    SELECT sale_date, sales_amount, CONVERT(DECIMAL(38,2), average_value) AS moving_average_3d
    FROM moving
    WHERE sale_date >= @start_date
    ORDER BY sale_date;
END;
GO
GRANT EXECUTE ON teabar_api.usp_SalesWindows TO teabar_manager;
