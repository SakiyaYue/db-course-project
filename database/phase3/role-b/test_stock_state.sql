-- B-only adapter for a disposable v1.0 test database. Omit when A's migration is present.
IF DB_NAME() <> N'TeabarDB_Phase3_B_Test'
    THROW 52960, N'测试适配列只能安装到 TeabarDB_Phase3_B_Test。', 1;

IF COL_LENGTH(N'dbo.SalesOrder', N'stock_state') IS NULL
BEGIN
    BEGIN TRANSACTION;
    ALTER TABLE dbo.SalesOrder ADD stock_state NVARCHAR(12) NULL;
    EXEC sys.sp_addextendedproperty N'TeabarDB.Phase3B.TestStockState', N'B fixture only';
    COMMIT TRANSACTION;
END;
