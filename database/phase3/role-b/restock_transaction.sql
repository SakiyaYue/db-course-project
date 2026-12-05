SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER PROCEDURE teabar_api.usp_CreateRestock @restock_id VARCHAR(128)
AS
BEGIN
    SET NOCOUNT ON;
    IF USER_NAME() <> N'dbo' AND COALESCE(IS_ROLEMEMBER(N'teabar_manager'), 0) <> 1
        THROW 52100, N'仅店长可以管理补货单。', 1;
    IF @restock_id IS NULL OR DATALENGTH(@restock_id) NOT BETWEEN 1 AND 10
       OR DATALENGTH(@restock_id) <> DATALENGTH(LTRIM(RTRIM(@restock_id)))
        THROW 52954, N'补货单编号须为无边缘空格的 1 至 10 字节。', 1;

    INSERT dbo.RestockOrder(restock_id) VALUES (@restock_id);
    SELECT restock_id, status, received_at FROM dbo.RestockOrder WHERE restock_id = @restock_id;
END;
GO
CREATE OR ALTER PROCEDURE teabar_api.usp_ReceiveRestock
    @restock_id VARCHAR(128),
    @lines teabar_api.RestockLines READONLY
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;
    SET IMPLICIT_TRANSACTIONS OFF;
    IF USER_NAME() <> N'dbo' AND COALESCE(IS_ROLEMEMBER(N'teabar_manager'), 0) <> 1
        THROW 52100, N'仅店长可以确认补货入库。', 1;
    IF @restock_id IS NULL OR DATALENGTH(@restock_id) NOT BETWEEN 1 AND 10
       OR DATALENGTH(@restock_id) <> DATALENGTH(LTRIM(RTRIM(@restock_id)))
        THROW 52954, N'补货单编号须为无边缘空格的 1 至 10 字节。', 1;
    IF NOT EXISTS (SELECT 1 FROM @lines) OR EXISTS (
        SELECT 1 FROM @lines
        WHERE DATALENGTH(ingredient_id) NOT BETWEEN 1 AND 10
           OR DATALENGTH(ingredient_id) <> DATALENGTH(LTRIM(RTRIM(ingredient_id)))
           OR quantity <= 0 OR quantity <> ROUND(quantity, 2, 1)
    )
        THROW 52955, N'补货须有合法原料编号和大于零、最多两位小数的数量。', 1;

    DECLARE @requested TABLE (
        ingredient_id VARCHAR(10) PRIMARY KEY, quantity DECIMAL(38,6) NOT NULL, has_fraction BIT NOT NULL
    );
    INSERT @requested(ingredient_id, quantity, has_fraction)
    SELECT ingredient_id, SUM(quantity), MAX(CASE WHEN quantity <> FLOOR(quantity) THEN 1 ELSE 0 END)
    FROM @lines GROUP BY ingredient_id;
    IF EXISTS (SELECT 1 FROM @requested WHERE quantity > 99999999.99)
        THROW 52956, N'补货总量超出库存精度。', 1;

    DECLARE @own_transaction BIT = IIF(@@TRANCOUNT = 0, 1, 0);
    DECLARE @saved BIT = 0, @context_id BIGINT, @status NVARCHAR(12);
    DECLARE @id VARCHAR(10), @last_id VARCHAR(10), @quantity DECIMAL(10,2);
    DECLARE @unit NVARCHAR(10), @stock DECIMAL(10,2), @received_at DATETIME2(0), @has_fraction BIT;
    BEGIN TRY
        IF @own_transaction = 1
            BEGIN TRANSACTION;
        ELSE
        BEGIN
            SAVE TRANSACTION phase3_b_restock;
            SET @saved = 1;
        END;

        SELECT @status = status FROM dbo.RestockOrder WITH (UPDLOCK, HOLDLOCK)
        WHERE restock_id = CONVERT(VARCHAR(10), @restock_id);
        IF @status IS NULL
            THROW 52954, N'补货单不存在。', 1;
        IF @status <> N'待入库'
            THROW 52957, N'补货单已入库，不能再次入库。', 1;

        EXEC teabar_api.usp_BeginStockAudit
            @operation = N'补货入库', @context_id = @context_id OUTPUT, @reference_id = @restock_id;

        -- Acquire inventory write locks through individual indexed updates in key order.
        SELECT @id = MIN(ingredient_id) FROM @requested;
        WHILE @id IS NOT NULL
        BEGIN
            SELECT @quantity = quantity, @has_fraction = has_fraction FROM @requested WHERE ingredient_id = @id;
            SET @unit = NULL;
            SELECT @unit = unit, @stock = stock FROM dbo.Ingredient WITH (UPDLOCK, HOLDLOCK)
            WHERE ingredient_id = @id;
            IF @unit IS NULL
                THROW 52955, N'补货明细包含不存在的原料。', 1;
            IF @unit = N'个' AND @has_fraction = 1
                THROW 52955, N'计件原料的补货量必须是整数。', 1;
            IF @stock + @quantity > 99999999.99
                THROW 52956, N'入库后的库存超出可保存范围。', 1;

            UPDATE dbo.Ingredient SET stock = stock + @quantity WHERE ingredient_id = @id;
            SET @last_id = @id;
            SELECT @id = MIN(ingredient_id) FROM @requested WHERE ingredient_id > @last_id;
        END;

        DELETE dbo.RestockItem WHERE restock_id = @restock_id;
        INSERT dbo.RestockItem(restock_id, ingredient_id, quantity)
        SELECT @restock_id, ingredient_id, quantity FROM @requested;
        SET @received_at = SYSDATETIME();
        UPDATE dbo.RestockOrder SET status = N'已入库', received_at = @received_at WHERE restock_id = @restock_id;
        EXEC teabar_api.usp_EndStockAudit @context_id;

        IF @own_transaction = 1 COMMIT TRANSACTION;
        SELECT CONVERT(VARCHAR(10), @restock_id) AS restock_id, N'已入库' AS status,
               @received_at AS received_at;
    END TRY
    BEGIN CATCH
        IF @own_transaction = 1 AND XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        ELSE IF @saved = 1 AND XACT_STATE() = 1 ROLLBACK TRANSACTION phase3_b_restock;
        THROW;
    END CATCH;
END;
GO
GRANT EXECUTE ON teabar_api.usp_CreateRestock TO teabar_manager;
GRANT EXECUTE ON teabar_api.usp_ReceiveRestock TO teabar_manager;
