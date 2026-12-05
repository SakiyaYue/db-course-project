-- Use fixture_reset.sql and fixture_setup.sql first on a disposable, fully integrated test database.
SET NOCOUNT ON;
SET XACT_ABORT ON;
IF DB_NAME() <> N'TeabarDB_Phase3_AB_Test' OR @@TRANCOUNT <> 0
    THROW 52960, N'A/B 正式联测要求专用测试库和无外层事务的连接。', 1;
IF EXISTS (SELECT 1 FROM sys.extended_properties WHERE name = N'TeabarDB.Phase3B.TestStockState')
   OR NOT EXISTS (SELECT 1 FROM sys.extended_properties
                  WHERE class = 0 AND name = N'TeabarDB.Phase3AB.Installed')
    THROW 52960, N'A/B 正式联测要求 A 的正式迁移，不能使用 B 的测试适配列。', 1;
IF (SELECT COUNT(*) FROM dbo.Ingredient WHERE (ingredient_id = 'B3TP' AND stock = 10)
       OR (ingredient_id = 'B3TQ' AND stock = 8)) <> 2
   OR (SELECT COUNT(*) FROM dbo.SalesOrder WHERE order_id IN ('B3TO', 'B3TO0', 'B3TOOLD')
           AND status = N'待取餐') <> 3
    THROW 52960, N'请先重置并重新装载 P/Q 测试夹具。', 1;

-- Exercise A's actual payment and completion procedures as the normal database users.
DECLARE @points INT;
BEGIN TRY
    BEGIN TRANSACTION;
    SET @points = (SELECT points FROM dbo.Member WHERE member_id = 'M001');
    EXECUTE AS USER = N'web_member_a';
    EXEC teabar_api.usp_PlacePaidOrderJson N'B3TABPAY',
        N'[{"item_id":"B3TABITEM","product_id":"B3TP","quantity":2}]',
        N'[{"item_id":"B3TABITEM","spec_id":"S001"},{"item_id":"B3TABITEM","spec_id":"S004"},{"item_id":"B3TABITEM","spec_id":"S007"}]',
        N'[]', 1;
    REVERT;
    IF (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TP') <> 10
       OR NOT EXISTS (SELECT 1 FROM dbo.SalesOrder WHERE order_id = 'B3TABPAY'
                      AND status = N'排队中' AND stock_state = N'待扣减')
       OR NOT EXISTS (SELECT 1 FROM dbo.OrderItemIngredient WHERE item_id = 'B3TABITEM' AND amount = 2)
        THROW 52961, N'A 的付款应保存快照且暂不扣库存。', 1;

    EXECUTE AS USER = N'web_manager';
    EXEC teabar_api.usp_AdvanceOrder 'B3TO', N'已完成';
    EXEC teabar_api.usp_AdvanceOrder 'B3TOOLD', N'已完成';
    BEGIN TRY
        EXEC teabar_api.usp_AdvanceOrder 'B3TO', N'已完成';
        THROW 52961, N'A 的正式过程未拒绝重复完成。', 1;
    END TRY
    BEGIN CATCH
        IF ERROR_NUMBER() <> 52103 THROW;
    END CATCH;
    REVERT;
    IF (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TP') <> 8
       OR (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TQ') <> 7
       OR (SELECT points FROM dbo.Member WHERE member_id = 'M001') <> @points + 40
       OR (SELECT COUNT(*) FROM dbo.SalesOrder WHERE order_id IN ('B3TO', 'B3TOOLD')
           AND status = N'已完成' AND stock_state = N'已扣减') <> 2
       OR (SELECT COUNT(*) FROM dbo.StockAudit WHERE reference_id = 'B3TO' AND operation = N'订单扣减'
           AND actor_user = N'web_manager' AND ((ingredient_id = 'B3TP' AND stock_before = 10 AND stock_after = 8)
            OR (ingredient_id = 'B3TQ' AND stock_before = 8 AND stock_after = 7))) <> 2
       OR EXISTS (SELECT 1 FROM dbo.StockAudit WHERE reference_id = 'B3TOOLD')
       OR EXISTS (SELECT 1 FROM dbo.StockAuditContext WHERE session_id = @@SPID)
        THROW 52961, N'A 的正式完成、旧单兼容、积分或 B 的审计不符合约定。', 1;
    ROLLBACK TRANSACTION;
    SELECT 'ab.paid-snapshot-completion-and-legacy' AS test_case, 'PASS' AS outcome;

    BEGIN TRANSACTION;
    EXECUTE AS USER = N'web_manager';
    EXEC teabar_api.usp_AdvanceOrder 'B3TO0', N'已完成';
    BEGIN TRY
        EXEC teabar_api.usp_AdvanceOrder 'B3TO', N'已完成';
        THROW 52961, N'库存不足却允许完成。', 1;
    END TRY
    BEGIN CATCH
        IF ERROR_NUMBER() <> 52016 THROW;
    END CATCH;
    REVERT;
    IF (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TP') <> 0
       OR (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TQ') <> 8
       OR (SELECT points FROM dbo.Member WHERE member_id = 'M001') <> @points + 100
       OR (SELECT status FROM dbo.SalesOrder WHERE order_id = 'B3TO0') <> N'已完成'
       OR (SELECT COUNT(*) FROM dbo.SalesOrder WHERE order_id = 'B3TO'
           AND status = N'待取餐' AND stock_state = N'待扣减') <> 1
       OR EXISTS (SELECT 1 FROM dbo.StockAudit WHERE reference_id = 'B3TO')
        THROW 52961, N'零库存成功或后续库存不足的回滚不符合约定。', 1;
    ROLLBACK TRANSACTION;
    SELECT 'ab.exact-zero-and-insufficient-stock' AS test_case, 'PASS' AS outcome;

    BEGIN TRANSACTION;
    UPDATE dbo.SalesOrder SET status = N'排队中' WHERE order_id IN ('B3TO', 'B3TOOLD');
    EXECUTE AS USER = N'web_manager';
    EXEC teabar_api.usp_RefundOrder 'B3TO';
    EXEC teabar_api.usp_RefundOrder 'B3TOOLD';
    REVERT;
    IF (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TP') <> 11
       OR (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TQ') <> 8
       OR NOT EXISTS (SELECT 1 FROM dbo.SalesOrder WHERE order_id = 'B3TO'
                      AND status = N'已取消' AND stock_state = N'无需扣减')
       OR NOT EXISTS (SELECT 1 FROM dbo.SalesOrder WHERE order_id = 'B3TOOLD'
                      AND status = N'已取消' AND stock_state = N'已返库')
       OR EXISTS (SELECT 1 FROM dbo.StockAudit WHERE reference_id = 'B3TO')
       OR NOT EXISTS (SELECT 1 FROM dbo.StockAudit WHERE reference_id = 'B3TOOLD' AND operation = N'订单退款'
                      AND ingredient_id = 'B3TP' AND stock_delta = 1 AND actor_user = N'web_manager')
        THROW 52961, N'A 的正式退款返库或 B 的审计不符合约定。', 1;
    ROLLBACK TRANSACTION;
    SELECT 'ab.undebited-and-legacy-refunds' AS test_case, 'PASS' AS outcome;

    -- A test trigger fails only after it has observed A's actual stock and audit writes.
    BEGIN TRANSACTION;
    EXEC(N'CREATE TRIGGER dbo.trg_B3T_AbortCompletion ON dbo.SalesOrder AFTER UPDATE AS
    BEGIN
        IF EXISTS (SELECT 1 FROM inserted WHERE order_id = ''B3TO'' AND status = N''已完成'')
            AND (SELECT COUNT(*) FROM dbo.StockAudit
                 WHERE reference_id = ''B3TO'' AND operation = N''订单扣减'') = 2
            AND (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = ''B3TP'') = 8
            AND (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = ''B3TQ'') = 7
            THROW 52962, N''已观察到 A 扣库和 B 审计，测试中止。'', 1;
    END;');
    EXECUTE AS USER = N'web_manager';
    BEGIN TRY
        EXEC teabar_api.usp_AdvanceOrder 'B3TO', N'已完成';
        THROW 52961, N'完成过程中没有观察到约定的审计与扣库顺序。', 1;
    END TRY
    BEGIN CATCH
        IF ERROR_NUMBER() <> 52962 THROW;
    END CATCH;
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    REVERT;
    IF (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TP') <> 10
       OR (SELECT stock FROM dbo.Ingredient WHERE ingredient_id = 'B3TQ') <> 8
       OR (SELECT points FROM dbo.Member WHERE member_id = 'M001') <> @points
       OR (SELECT COUNT(*) FROM dbo.SalesOrder WHERE order_id = 'B3TO'
           AND status = N'待取餐' AND stock_state = N'待扣减') <> 1
       OR EXISTS (SELECT 1 FROM dbo.StockAudit WHERE reference_id = 'B3TO')
       OR OBJECT_ID(N'dbo.trg_B3T_AbortCompletion', N'TR') IS NOT NULL
        THROW 52961, N'A/B 的扣库后故障未完整回滚。', 1;
    SELECT 'ab.failure-after-deduction' AS test_case, 'PASS' AS outcome;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    IF USER_NAME() IN (N'web_manager', N'web_member_a') REVERT;
    THROW;
END CATCH;
