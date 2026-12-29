IF DB_NAME() <> N'TeabarDB_Phase4_Test' THROW 53200, N'仅限第四阶段实验库', 1;
IF TYPE_ID(N'teabar_api.ArrivalChanges') IS NULL
    EXEC(N'CREATE TYPE teabar_api.ArrivalChanges AS TABLE (
        ingredient_id varchar(10) PRIMARY KEY, actual_qty decimal(19,6) NOT NULL,
        reason nvarchar(200) NULL
    )');

-- 仅成功确认占用运行编号，失败后允许重试。零需求也保留一次确认。
IF OBJECT_ID(N'dbo.ForecastReceipt', N'U') IS NULL
    CREATE TABLE dbo.ForecastReceipt (
        run_id bigint PRIMARY KEY REFERENCES dbo.prediction_run,
        restock_id varchar(10) NULL REFERENCES dbo.RestockOrder,
        status nvarchar(10) NOT NULL,
        confirmed_at datetime2(3) NOT NULL DEFAULT SYSDATETIME(),
        confirmed_by sysname NOT NULL DEFAULT USER_NAME(),
        CHECK ((status=N'已入库' AND restock_id IS NOT NULL)
            OR (status IN (N'无需补货',N'未到货') AND restock_id IS NULL))
    );
IF OBJECT_ID(N'dbo.ForecastFeedback', N'U') IS NULL
    CREATE TABLE dbo.ForecastFeedback (
        run_id bigint REFERENCES dbo.ForecastReceipt,
        ingredient_id varchar(10),
        actual_qty decimal(10,2) NOT NULL CHECK(actual_qty >= 0),
        stock_before decimal(10,2) NOT NULL,
        stock_after decimal(10,2) NOT NULL,
        reason nvarchar(200) NULL,
        PRIMARY KEY(run_id,ingredient_id),
        FOREIGN KEY(run_id,ingredient_id) REFERENCES dbo.restock_suggestion,
        CHECK(stock_after = stock_before + actual_qty)
    );
IF OBJECT_ID(N'dbo.ForecastFailure', N'U') IS NULL
    CREATE TABLE dbo.ForecastFailure (
        attempt_id bigint IDENTITY PRIMARY KEY, requested_run bigint,
        business_date date, failed_at datetime2(3) NOT NULL DEFAULT SYSDATETIME(),
        actor sysname NOT NULL DEFAULT USER_NAME(), error_number int NOT NULL,
        message nvarchar(2048) NOT NULL
    );
GO
CREATE OR ALTER VIEW teabar_api.vw_ForecastFeedback AS
SELECT h.run_id, r.prediction_date, h.restock_id, h.status, h.confirmed_at, h.confirmed_by,
       s.ingredient_id, i.ingredient_name, i.unit, s.predicted_usage, s.safety_stock,
       s.suggested_qty, f.actual_qty, f.stock_before, f.stock_after, f.reason
FROM dbo.ForecastReceipt h
JOIN dbo.prediction_run r ON r.run_id=h.run_id
JOIN dbo.ForecastFeedback f ON f.run_id=h.run_id
JOIN dbo.restock_suggestion s ON s.run_id=f.run_id AND s.ingredient_id=f.ingredient_id
JOIN dbo.Ingredient i ON i.ingredient_id=f.ingredient_id;
GO
CREATE OR ALTER VIEW teabar_api.vw_ForecastProducts AS
SELECT p.run_id, p.product_id, g.product_name, p.predicted_qty, p.planned_qty,
       u.ingredient_id, u.usage_qty
FROM dbo.prediction_result p
JOIN dbo.Product g ON g.product_id=p.product_id
JOIN dbo.prediction_ingredient_usage u ON u.run_id=p.run_id AND u.product_id=p.product_id;
GO
-- 预览与确认共用选择规则。四款在售商品和九种原料必须全部覆盖。
CREATE OR ALTER PROCEDURE teabar_api.usp_SelectForecast
    @day date, @run bigint OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @run=NULL;
    SELECT TOP (1) @run=r.run_id
    FROM dbo.prediction_run r WITH (HOLDLOCK)
    WHERE r.status='SUCCESS' AND r.finished_at IS NOT NULL AND r.prediction_date=@day
      AND (SELECT COUNT(*) FROM dbo.prediction_result WHERE run_id=r.run_id)=4
      AND (SELECT COUNT(*) FROM dbo.restock_suggestion WHERE run_id=r.run_id)=9
      AND (SELECT COUNT(*) FROM dbo.prediction_ingredient_usage WHERE run_id=r.run_id)=36
      AND NOT EXISTS (
          SELECT product_id FROM dbo.Product WHERE status=N'在售'
          EXCEPT SELECT product_id FROM dbo.prediction_result WHERE run_id=r.run_id
      )
      AND NOT EXISTS (
          SELECT ingredient_id FROM dbo.Ingredient
          EXCEPT SELECT ingredient_id FROM dbo.restock_suggestion WHERE run_id=r.run_id
      )
    ORDER BY r.finished_at DESC, r.run_id DESC;
    IF @run IS NULL THROW 53201, N'指定日期没有完整的成功预测', 1;
END;
GO
CREATE OR ALTER PROCEDURE teabar_api.usp_PreviewForecast @day date
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @run bigint;
    EXEC teabar_api.usp_SelectForecast @day, @run OUTPUT;
    SELECT s.run_id, s.ingredient_id, i.ingredient_name, i.unit, s.predicted_usage,
           s.safety_stock, s.current_stock AS forecast_stock, i.stock AS live_stock, s.suggested_qty,
           h.status AS receipt_status
    FROM dbo.restock_suggestion s
    JOIN dbo.Ingredient i ON i.ingredient_id=s.ingredient_id
    LEFT JOIN dbo.ForecastReceipt h ON h.run_id=s.run_id
    WHERE s.run_id=@run ORDER BY s.ingredient_id;
END;
GO
CREATE OR ALTER PROCEDURE teabar_api.usp_ReceiveForecast
    @day date, @expected_run bigint, @changes teabar_api.ArrivalChanges READONLY
AS
BEGIN
    SET NOCOUNT ON;
    SET IMPLICIT_TRANSACTIONS OFF;
    SET XACT_ABORT ON;
    IF USER_NAME() <> N'dbo' AND COALESCE(IS_ROLEMEMBER(N'teabar_manager'),0)<>1
        THROW 52100, N'仅店长可以确认入库', 1;
    IF @@TRANCOUNT<>0 THROW 53202, N'请使用独立连接确认入库', 1;
    DECLARE @run bigint, @lock int, @id varchar(10), @order_id varchar(10);
    DECLARE @lines teabar_api.RestockLines;
    DECLARE @received TABLE(restock_id varchar(10), status nvarchar(12), received_at datetime2);
    BEGIN TRY
        BEGIN TRANSACTION;
        EXEC @lock=sys.sp_getapplock @Resource=N'forecast_restock', @LockMode='Exclusive',
             @LockOwner='Transaction', @LockTimeout=10000;
        IF @lock<0 THROW 53203, N'等待补货确认超时', 1;
        EXEC teabar_api.usp_SelectForecast @day, @run OUTPUT;
        IF @expected_run IS NULL OR @run<>@expected_run THROW 53204, N'预测已变化，请重新查看', 1;
        IF EXISTS (SELECT 1 FROM dbo.ForecastReceipt WHERE run_id=@run)
            THROW 53205, N'该批次已经确认', 1;

        -- 用原料编号顺序锁定全部库存，防止查看后到货前发生变化。
        SELECT @id=MIN(ingredient_id) FROM dbo.restock_suggestion WHERE run_id=@run;
        WHILE @id IS NOT NULL
        BEGIN
            IF NOT EXISTS (
                SELECT 1 FROM dbo.Ingredient i WITH (UPDLOCK,HOLDLOCK)
                JOIN dbo.restock_suggestion s ON s.ingredient_id=i.ingredient_id
                WHERE s.run_id=@run AND i.ingredient_id=@id AND i.stock=s.current_stock
            ) THROW 53206, N'库存已变化，请重新预测并查看', 1;
            SELECT @id=MIN(ingredient_id) FROM dbo.restock_suggestion
            WHERE run_id=@run AND ingredient_id>@id;
        END;
        IF EXISTS (
            SELECT 1 FROM dbo.restock_suggestion s
            JOIN dbo.Ingredient i ON i.ingredient_id=s.ingredient_id
            CROSS APPLY (SELECT SUM(usage_qty) qty FROM dbo.prediction_ingredient_usage
                         WHERE run_id=@run AND ingredient_id=s.ingredient_id) u
            WHERE s.run_id=@run AND (
                s.predicted_usage<>CASE WHEN i.unit=N'个' THEN CAST(CEILING(u.qty) AS decimal(18,2))
                   ELSE CAST(CEILING(CAST(u.qty AS decimal(24,8))*100)/100.0 AS decimal(18,2)) END
                OR s.suggested_qty<>CASE WHEN s.current_stock>=s.predicted_usage+s.safety_stock THEN 0
                   ELSE s.predicted_usage+s.safety_stock-s.current_stock END)
        ) THROW 53207, N'预测用量或建议量不一致', 1;
        IF EXISTS (
            SELECT 1 FROM @changes c
            LEFT JOIN dbo.restock_suggestion s ON s.ingredient_id=c.ingredient_id AND s.run_id=@run
            WHERE s.ingredient_id IS NULL OR c.actual_qty<0 OR c.actual_qty<>ROUND(c.actual_qty,2,1)
               OR (c.actual_qty<>s.suggested_qty AND NULLIF(TRIM(c.reason),N'') IS NULL)
               OR (s.suggested_qty=0 AND c.actual_qty>0)
        ) THROW 53208, N'到货量无效、原料不在建议中或缺少差异原因', 1;

        INSERT @lines(ingredient_id,quantity)
        SELECT s.ingredient_id, COALESCE(c.actual_qty,s.suggested_qty)
        FROM dbo.restock_suggestion s LEFT JOIN @changes c ON c.ingredient_id=s.ingredient_id
        WHERE s.run_id=@run AND COALESCE(c.actual_qty,s.suggested_qty)>0;
        IF EXISTS (SELECT 1 FROM @lines)
        BEGIN
            IF @run>999999999 THROW 53209, N'批次号超出补货单编号范围', 1;
            SET @order_id=CONCAT('F',@run);
            INSERT dbo.RestockOrder(restock_id) VALUES (@order_id);
            INSERT @received EXEC teabar_api.usp_ReceiveRestock @order_id,@lines;
        END;
        INSERT dbo.ForecastReceipt(run_id,restock_id,status)
        VALUES(@run,@order_id,CASE WHEN @order_id IS NOT NULL THEN N'已入库'
             WHEN EXISTS (SELECT 1 FROM dbo.restock_suggestion WHERE run_id=@run AND suggested_qty>0)
             THEN N'未到货' ELSE N'无需补货' END);
        INSERT dbo.ForecastFeedback(run_id,ingredient_id,actual_qty,stock_before,stock_after,reason)
        SELECT @run, s.ingredient_id, COALESCE(c.actual_qty,s.suggested_qty), s.current_stock, i.stock, c.reason
        FROM dbo.restock_suggestion s JOIN dbo.Ingredient i ON i.ingredient_id=s.ingredient_id
        LEFT JOIN @changes c ON c.ingredient_id=s.ingredient_id
        WHERE s.run_id=@run;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
        INSERT dbo.ForecastFailure(requested_run,business_date,error_number,message)
        VALUES(@expected_run,@day,ERROR_NUMBER(),ERROR_MESSAGE());
        THROW;
    END CATCH;
END;
GO
GRANT EXECUTE, REFERENCES ON TYPE::teabar_api.ArrivalChanges TO teabar_manager;
GRANT EXECUTE ON teabar_api.usp_PreviewForecast TO teabar_manager;
GRANT EXECUTE ON teabar_api.usp_ReceiveForecast TO teabar_manager;
GRANT SELECT ON teabar_api.vw_ForecastFeedback TO teabar_manager;
GRANT SELECT ON teabar_api.vw_ForecastProducts TO teabar_manager;
GRANT SELECT ON dbo.ForecastFailure TO teabar_manager;
