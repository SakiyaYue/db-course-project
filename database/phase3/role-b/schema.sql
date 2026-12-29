SET NOCOUNT ON;
SET XACT_ABORT ON;

-- 第四阶段独立实验库使用自己的历史表，复用补货对象而不伪造 v1.0 版本标记。
IF DB_NAME() = N'TeabarDB' OR NOT EXISTS (
    SELECT 1 FROM sys.extended_properties
    WHERE class = 0 AND name = N'TeabarDB.SchemaVersion'
      AND CONVERT(NVARCHAR(20), value) IN (N'1.0', N'2.0')
)
   AND NOT (DB_NAME() = N'TeabarDB_Phase4_Test'
            AND OBJECT_ID(N'dbo.DailyStock', N'U') IS NOT NULL
            AND OBJECT_ID(N'dbo.prediction_run', N'U') IS NOT NULL
            AND COL_LENGTH(N'dbo.SalesOrder', N'stock_state') IS NOT NULL
            AND COL_LENGTH(N'dbo.OrderItem', N'paid_amount') IS NOT NULL)
    THROW 52950, N'需要 v1.0 项目副本或已准备历史和预测表的第四阶段实验库。', 1;

BEGIN TRANSACTION;

IF OBJECT_ID(N'dbo.RestockOrder', N'U') IS NULL
    CREATE TABLE dbo.RestockOrder (
        restock_id VARCHAR(10) NOT NULL CONSTRAINT PK_RestockOrder PRIMARY KEY,
        status NVARCHAR(12) NOT NULL CONSTRAINT DF_RestockOrder_Status DEFAULT N'待入库',
        received_at DATETIME2(0) NULL,
        CONSTRAINT CK_RestockOrder_Id CHECK (LEN(LTRIM(RTRIM(restock_id))) > 0),
        CONSTRAINT CK_RestockOrder_State CHECK (
            (status = N'待入库' AND received_at IS NULL)
            OR (status = N'已入库' AND received_at IS NOT NULL)
        )
    );

IF OBJECT_ID(N'dbo.RestockItem', N'U') IS NULL
    CREATE TABLE dbo.RestockItem (
        restock_id VARCHAR(10) NOT NULL,
        ingredient_id VARCHAR(10) NOT NULL,
        quantity DECIMAL(10,2) NOT NULL CONSTRAINT CK_RestockItem_Quantity CHECK (quantity > 0),
        CONSTRAINT PK_RestockItem PRIMARY KEY (restock_id, ingredient_id),
        CONSTRAINT FK_RestockItem_Order FOREIGN KEY (restock_id) REFERENCES dbo.RestockOrder(restock_id),
        CONSTRAINT FK_RestockItem_Ingredient FOREIGN KEY (ingredient_id) REFERENCES dbo.Ingredient(ingredient_id)
    );

IF OBJECT_ID(N'dbo.StockAudit', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.StockAudit (
        audit_id BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_StockAudit PRIMARY KEY,
        ingredient_id VARCHAR(10) NOT NULL,
        stock_before DECIMAL(10,2) NOT NULL,
        stock_after DECIMAL(10,2) NOT NULL,
        stock_delta AS CONVERT(DECIMAL(10,2), stock_after - stock_before) PERSISTED,
        changed_at DATETIME2(3) NOT NULL,
        operation NVARCHAR(20) NOT NULL,
        reference_id VARCHAR(10) NULL,
        employee_id VARCHAR(10) NULL,
        actor_login SYSNAME NOT NULL,
        actor_user SYSNAME NOT NULL,
        original_login SYSNAME NULL,
        reason NVARCHAR(200) NULL
    );
END;

-- The A bootstrap already stores the effective user in actor_login.
-- Legacy B recorded the original server login in actor_login. A did not.
DECLARE @legacy_b_audit BIT = IIF(COL_LENGTH(N'dbo.StockAudit', N'actor_user') IS NULL, 0, 1);
IF COL_LENGTH(N'dbo.StockAudit', N'actor_user') IS NULL
BEGIN
    ALTER TABLE dbo.StockAudit ADD actor_user SYSNAME NULL;
    EXEC(N'UPDATE dbo.StockAudit SET actor_user = actor_login;
           ALTER TABLE dbo.StockAudit ALTER COLUMN actor_user SYSNAME NOT NULL;');
END;
IF COL_LENGTH(N'dbo.StockAudit', N'original_login') IS NULL
BEGIN
    ALTER TABLE dbo.StockAudit ADD original_login SYSNAME NULL;
    IF @legacy_b_audit = 1
        EXEC(N'UPDATE dbo.StockAudit SET original_login = actor_login;');
END;
IF NOT EXISTS (SELECT 1 FROM sys.indexes
               WHERE object_id = OBJECT_ID(N'dbo.StockAudit') AND name = N'IX_StockAudit_Reference')
    CREATE INDEX IX_StockAudit_Reference ON dbo.StockAudit(operation, reference_id, audit_id);

-- Only the internal, ownership-chained procedures can supply audit metadata.
IF OBJECT_ID(N'dbo.StockAuditContext', N'U') IS NULL
    CREATE TABLE dbo.StockAuditContext (
        session_id INT NOT NULL,
        transaction_id BIGINT NOT NULL,
        context_id BIGINT IDENTITY(1,1) NOT NULL,
        operation NVARCHAR(20) NOT NULL,
        reference_id VARCHAR(10) NULL,
        employee_id VARCHAR(10) NULL,
        reason NVARCHAR(200) NULL,
        CONSTRAINT PK_StockAuditContext PRIMARY KEY (session_id, context_id)
    );
IF COL_LENGTH(N'dbo.StockAuditContext', N'transaction_id') IS NULL
    ALTER TABLE dbo.StockAuditContext ADD transaction_id BIGINT NULL;

IF OBJECT_ID(N'dbo.ProductCategory', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.ProductCategory (
        category_id VARCHAR(10) NOT NULL CONSTRAINT PK_ProductCategory PRIMARY KEY,
        category_name NVARCHAR(50) NOT NULL,
        parent_id VARCHAR(10) NULL,
        CONSTRAINT FK_ProductCategory_Parent FOREIGN KEY (parent_id) REFERENCES dbo.ProductCategory(category_id),
        CONSTRAINT CK_ProductCategory_Id CHECK (
            LEN(category_id) > 0 AND category_id COLLATE Latin1_General_100_BIN2 NOT LIKE '%[^-A-Za-z0-9_]%'
        ),
        CONSTRAINT CK_ProductCategory_Name CHECK (LEN(LTRIM(RTRIM(category_name))) > 0),
        CONSTRAINT CK_ProductCategory_Parent CHECK (parent_id <> category_id)
    );
    CREATE INDEX IX_ProductCategory_Parent ON dbo.ProductCategory(parent_id, category_id);
END;

IF COL_LENGTH(N'dbo.Product', N'category_id') IS NULL
    ALTER TABLE dbo.Product ADD category_id VARCHAR(10) NULL
        CONSTRAINT FK_Product_Category REFERENCES dbo.ProductCategory(category_id);

IF TYPE_ID(N'teabar_api.RestockLines') IS NULL
    EXEC(N'CREATE TYPE teabar_api.RestockLines AS TABLE (
        ingredient_id VARCHAR(128) NOT NULL,
        quantity DECIMAL(19,6) NOT NULL
    );');

IF COL_LENGTH(N'dbo.OrderItem', N'paid_amount') IS NULL
    EXEC(N'CREATE OR ALTER VIEW teabar_api.vw_OrderLineSettlement AS
           SELECT item_id, order_id, product_id, quantity, sub_amount AS paid_amount FROM dbo.OrderItem;');
ELSE
    EXEC(N'CREATE OR ALTER VIEW teabar_api.vw_OrderLineSettlement AS
           SELECT item_id, order_id, product_id, quantity, paid_amount FROM dbo.OrderItem;');

GRANT SELECT ON dbo.RestockOrder TO teabar_manager;
GRANT SELECT ON dbo.RestockItem TO teabar_manager;
GRANT SELECT ON dbo.StockAudit TO teabar_manager;
GRANT SELECT ON dbo.ProductCategory TO teabar_manager;
GRANT EXECUTE, REFERENCES ON TYPE::teabar_api.RestockLines TO teabar_manager;

COMMIT TRANSACTION;
