-- Run after fixture_setup.sql, on the B or A/B test database.
IF DB_NAME() NOT IN (N'TeabarDB_Phase3_B_Test', N'TeabarDB_Phase3_AB_Test')
    THROW 52960, N'只能在 B 或 A/B 专用测试库执行验收。', 1;
GO
SET NOCOUNT ON;
DECLARE @lines teabar_api.RestockLines;
INSERT @lines VALUES ('B3TP', 2), ('B3TP', 3);
BEGIN TRY
    EXECUTE AS USER = N'web_manager';
    EXEC teabar_api.usp_CreateRestock 'B3TRADHOC';
    EXEC teabar_api.usp_ReceiveRestock 'B3TRST', @lines;
    REVERT;
END TRY
BEGIN CATCH
    IF USER_NAME() = N'web_manager' REVERT;
    THROW;
END CATCH;
IF (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TP') <> 15
   OR (SELECT COUNT(*) FROM dbo.RestockItem WHERE restock_id = 'B3TRST'
       AND ingredient_id = 'B3TP' AND quantity = 5) <> 1
   OR NOT EXISTS (SELECT 1 FROM dbo.RestockOrder
                  WHERE restock_id = 'B3TRST' AND status = N'已入库' AND received_at IS NOT NULL)
   OR NOT EXISTS (SELECT 1 FROM dbo.RestockOrder
                  WHERE restock_id = 'B3TRADHOC' AND status = N'待入库' AND received_at IS NULL)
   OR NOT EXISTS (SELECT 1 FROM dbo.StockAudit WHERE reference_id = 'B3TRST' AND operation = N'补货入库'
                  AND stock_before = 10 AND stock_after = 15 AND stock_delta = 5
                  AND original_login = ORIGINAL_LOGIN() AND actor_user = N'web_manager' AND employee_id IS NULL)
   OR EXISTS (SELECT 1 FROM dbo.StockAuditContext WHERE session_id = @@SPID)
    THROW 52961, N'店长补货提交结果不符合预期。', 1;
SELECT 'restock.commit' AS test_case, 'PASS' AS outcome, 15 AS P;

DECLARE @received_at DATETIME2(0) = (SELECT received_at FROM dbo.RestockOrder WHERE restock_id = 'B3TRST');
BEGIN TRY
    EXEC teabar_api.usp_ReceiveRestock 'B3TRST', @lines;
    THROW 52961, N'已入库单重复执行没有报错。', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 52957 THROW;
END CATCH;
IF (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TP') <> 15
   OR (SELECT received_at FROM dbo.RestockOrder WHERE restock_id = 'B3TRST') <> @received_at
   OR (SELECT COUNT(*) FROM dbo.StockAudit WHERE reference_id = 'B3TRST') <> 1
    THROW 52961, N'重复调用产生了二次写入。', 1;
SELECT 'restock.repeat' AS test_case, 'PASS' AS outcome, 15 AS P;
GO
SET NOCOUNT ON;
DECLARE @lines teabar_api.RestockLines;
INSERT @lines VALUES ('B3TP', 5), ('B3TQ', 1);

-- Reject the final status update, after the procedure has executed stock and detail writes.
UPDATE dbo.Ingredient SET stock = 10 WHERE ingredient_id = 'B3TP';
ALTER TABLE dbo.RestockOrder WITH CHECK ADD CONSTRAINT CK_B3T_InjectRestockFailure
CHECK (restock_id <> 'B3TRFAIL' OR status <> N'已入库');
BEGIN TRY
    EXEC teabar_api.usp_ReceiveRestock 'B3TRFAIL', @lines;
    THROW 52961, N'未触发预置的补货中途错误。', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 547 OR ERROR_MESSAGE() NOT LIKE N'%CK_B3T_InjectRestockFailure%' THROW;
END CATCH;
ALTER TABLE dbo.RestockOrder DROP CONSTRAINT CK_B3T_InjectRestockFailure;

IF @@TRANCOUNT <> 0 OR (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TP') <> 10
   OR (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TQ') <> 8
   OR NOT EXISTS (SELECT 1 FROM dbo.RestockOrder
                  WHERE restock_id = 'B3TRFAIL' AND status = N'待入库' AND received_at IS NULL)
   OR (SELECT COUNT(*) FROM dbo.RestockItem WHERE restock_id = 'B3TRFAIL') <> 1
   OR NOT EXISTS (SELECT 1 FROM dbo.RestockItem
                  WHERE restock_id = 'B3TRFAIL' AND ingredient_id = 'B3TP' AND quantity = 1)
   OR EXISTS (SELECT 1 FROM dbo.StockAudit WHERE reference_id = 'B3TRFAIL')
   OR EXISTS (SELECT 1 FROM dbo.StockAuditContext WHERE session_id = @@SPID)
    THROW 52961, N'补货中途失败后未完整恢复。', 1;
SELECT 'restock.failure-after-stock-write' AS test_case, 'PASS' AS outcome, 10 AS P, 8 AS Q;
GO
SET NOCOUNT ON;
DECLARE @lines teabar_api.RestockLines;
DECLARE @cases TABLE (seq INT IDENTITY PRIMARY KEY, ingredient_id VARCHAR(128), quantity DECIMAL(19,6));
INSERT @cases(ingredient_id, quantity)
VALUES ('B3TP', -1), ('B3TP', 0), ('B3TP', 0.5), ('B3TP', 1.001), ('B3TZ', 1), (NULL, NULL);
DECLARE @i INT = 1, @n INT = (SELECT COUNT(*) FROM @cases);
WHILE @i <= @n
BEGIN
    DELETE FROM @lines;
    INSERT @lines SELECT ingredient_id, quantity FROM @cases WHERE seq = @i AND ingredient_id IS NOT NULL;
    BEGIN TRY
        EXEC teabar_api.usp_ReceiveRestock 'B3TRBAD', @lines;
        THROW 52961, N'非法补货输入未被拒绝。', 1;
    END TRY
    BEGIN CATCH
        IF ERROR_NUMBER() <> 52955 THROW;
    END CATCH;
    SET @i += 1;
END;
DELETE FROM @lines;
INSERT @lines VALUES ('B3TP', 0.5), ('B3TP', 0.5);
BEGIN TRY
    EXEC teabar_api.usp_ReceiveRestock 'B3TRBAD', @lines;
    THROW 52961, N'两条非整数计件补货量被合并成整数后通过校验。', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 52955 THROW;
END CATCH;
IF EXISTS (SELECT 1 FROM dbo.StockAudit WHERE reference_id = 'B3TRBAD')
   OR EXISTS (SELECT 1 FROM dbo.RestockItem WHERE restock_id = 'B3TRBAD')
   OR (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TP') <> 10
    THROW 52961, N'非法补货产生记录。', 1;
SELECT 'restock.invalid-inputs' AS test_case, 'PASS' AS outcome, @n + 1 AS cases_checked;
GO
SET NOCOUNT ON;
DECLARE @lines teabar_api.RestockLines;
INSERT @lines VALUES ('B3TP', 100000000);
BEGIN TRY
    EXEC teabar_api.usp_ReceiveRestock 'B3TRBAD', @lines;
    THROW 52961, N'超出精度的补货总量未被拒绝。', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 52956 THROW;
END CATCH;

UPDATE @lines SET quantity = 99999999;
BEGIN TRY
    EXEC teabar_api.usp_ReceiveRestock 'B3TRBAD', @lines;
    THROW 52961, N'超出库存上限的补货未被拒绝。', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 52956 THROW;
END CATCH;

UPDATE @lines SET quantity = 2;
BEGIN TRY
    EXEC teabar_api.usp_ReceiveRestock 'B3TRNONE', @lines;
    THROW 52961, N'不存在的补货单未被拒绝。', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 52954 THROW;
END CATCH;
SELECT 'restock.overflow-and-missing-order' AS test_case, 'PASS' AS outcome;
GO
SET NOCOUNT ON;
DECLARE @lines teabar_api.RestockLines;
INSERT @lines VALUES ('B3TP', 5);
BEGIN TRANSACTION;
EXEC teabar_api.usp_ReceiveRestock 'B3TRWAIT', @lines;
IF @@TRANCOUNT <> 1 OR (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TP') <> 15
    THROW 52961, N'外层事务内的补货没有按约定执行。', 1;
ROLLBACK TRANSACTION;
IF (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TP') <> 10
   OR EXISTS (SELECT 1 FROM dbo.StockAudit WHERE reference_id = 'B3TRWAIT')
   OR EXISTS (SELECT 1 FROM dbo.RestockItem WHERE restock_id = 'B3TRWAIT')
   OR (SELECT status FROM dbo.RestockOrder WHERE restock_id = 'B3TRWAIT') <> N'待入库'
    THROW 52961, N'外层会话回滚后补货仍留下状态。', 1;
SELECT 'restock.outer-rollback' AS test_case, 'PASS' AS outcome;
GO
SET NOCOUNT ON;
BEGIN TRY
    EXECUTE AS USER = N'web_clerk';
    EXEC teabar_api.usp_CreateRestock 'B3TCLERK';
    REVERT;
    THROW 52961, N'店员有权创建补货单。', 1;
END TRY
BEGIN CATCH
    IF USER_NAME() = N'web_clerk' REVERT;
    IF ERROR_NUMBER() <> 229 THROW;
END CATCH;
SELECT 'restock.role-permissions' AS test_case, 'PASS' AS outcome;
